import Foundation
import AppKit
import CoreGraphics

struct PrintJob {
    let imageURL: URL
    let pixels: CGSize
    let layout: LayoutResult
    let sheet: SheetSize
    let paper: PaperPreset
    let intent: Intent
    let blackPoint: Bool
    let tagWithPaperProfile: Bool
    let queue: String
    let copies: Int
    let driver: DriverSettings
    let tone: Tone

    /// Runs the whole job. Returns a status message for the log.
    func run(dryRun: Bool) throws -> String {
        var lines: [String] = []

        let aspect = Double(pixels.width / max(pixels.height, 1))
        let wantW = Int((layout.rect.width / 72 * Printer.targetPPI).rounded())
        let tw = max(16, min(Int(pixels.width), wantW))
        let th = max(16, Int((Double(tw) / aspect).rounded()))
        if tw < wantW {
            lines.append("Source is smaller than \(Int(Printer.targetPPI)) ppi at this size, left at native resolution.")
        } else {
            lines.append("Resampled to \(tw) x \(th) px (\(Int(Printer.targetPPI)) ppi).")
        }

        let bw = driver.blackAndWhite != nil
        let converted = try ColorPipeline.convert(url: imageURL,
                                                  targetW: tw, targetH: th,
                                                  paperProfile: try ColorPipeline.target(paper: paper, driver: driver),
                                                  intent: bw ? .relative : intent,
                                                  blackPoint: bw ? true : blackPoint,
                                                  tagWithPaperProfile: bw ? false : tagWithPaperProfile,
                                                  tone: bw ? tone.withoutSaturation : tone)
        lines.append(contentsOf: converted.notes)
        var toneNotes: [String] = []
        if tone.brightness != 0 { toneNotes.append(String(format: "brightness %+d", Int(tone.brightness.rounded()))) }
        if tone.contrast != 0 { toneNotes.append(String(format: "contrast %+d", Int(tone.contrast.rounded()))) }
        if tone.saturation != 0 && !bw { toneNotes.append(String(format: "saturation %+d", Int(tone.saturation.rounded()))) }
        if !toneNotes.isEmpty { lines.append("Adjusted: " + toneNotes.joined(separator: ", ") + ".") }
        lines.append(ColorPipeline.describe(paper: paper, intent: intent, blackPoint: blackPoint, driver: driver))

        let pdf = try PDFWriter.write(image: converted.image, layout: layout, title: imageURL.displayName)

        if dryRun {
            DispatchQueue.main.async { NSWorkspace.shared.open(pdf) }
            lines.append("PDF opened in Preview (nothing was sent to the printer).")
            return lines.joined(separator: "\n")
        }

        let result = try Spooler.submit(pdf: pdf, queue: queue, sheet: sheet, bleed: layout.bleed,
                                        mediaCode: paper.mediaCode, copies: copies,
                                        driver: driver, title: imageURL.displayName)
        // CUPS has its own copy of the file now.
        try? FileManager.default.removeItem(at: pdf)
        lines.append(result)
        return lines.joined(separator: "\n")
    }
}

enum PDFWriter {
    static func write(image: CGImage, layout: LayoutResult, title: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(AppConfig.dataFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = dir.appendingPathComponent("\(safe)-\(stamp).pdf")

        var box = CGRect(x: 0, y: 0, width: layout.canvasW, height: layout.canvasH)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw PipelineError.failed("Could not create the PDF.")
        }
        ctx.beginPDFPage(nil)
        PDFWriter.drawPage(ctx: ctx, image: image, layout: layout)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// Draws a converted image into an already-open PDF page context, applying the landscape rotation
    /// and crop marks. Called by both single-image and multi-page PDF paths.
    static func drawPage(ctx: CGContext, image: CGImage, layout: LayoutResult) {
        if layout.landscape {
            // The sheet is always fed portrait, so a landscape page is the portrait page turned 90 degrees.
            ctx.translateBy(x: CGFloat(layout.canvasW), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.interpolationQuality = .high
        if let clip = layout.clip {
            // Fill: the photo is larger than its window, so crop it there.
            ctx.saveGState()
            ctx.clip(to: clip)
            ctx.draw(image, in: layout.rect)
            ctx.restoreGState()
        } else {
            ctx.draw(image, in: layout.rect)
        }

        if layout.cropMarks && !layout.bleed {
            // Stroke in the same color space as the image so the marks take the same path to the printer.
            if let cs = image.colorSpace, cs.model == .rgb {
                ctx.setStrokeColorSpace(cs)
                ctx.setStrokeColor([0, 0, 0, 1])
            } else {
                ctx.setStrokeColor(gray: 0, alpha: 1)
            }
            ctx.setLineWidth(0.5)
            for (a, b) in CropMarks.segments(for: layout.trim, scale: layout.markScale) {
                ctx.move(to: a)
                ctx.addLine(to: b)
            }
            ctx.strokePath()
        }
    }
}

enum Spooler {
    enum Preflight { case ok, offline(String), queued(Int) }

    /// Looks at the print queue (local only, never touches the USB link) before anything is sent.
    static func preflight(queue: String) -> Preflight {
        if Printer.requiresEpsonDriver && !Printer.queueUsesEpsonDriver(queue) {
            return .offline("The print queue \"\(queue)\" isn't using Epson's \(Printer.model) driver (AirPrint ignores the paper, quality and color settings), so nothing was sent. In System Settings > Printers & Scanners, add the printer again and pick \"\(Printer.fullName) Series\" under Use, or pick a queue marked Epson driver in Settings > Printer.")
        }
        if let p = CUPS.printer(queue), p.isOffline {
            return .offline("The printer looks offline or paused, so nothing was sent. Check that it is on and connected to the network (or USB), then try again.")
        }
        let jobs = CUPS.jobs(queue).count
        return jobs > 0 ? .queued(jobs) : .ok
    }

    /// Finds the CUPS queue to print to. If the saved name no longer exists (for example after the
    /// printer was re-added over the network), falls back to a queue with the printer's model in its name.
    /// For printers that need Epson's driver, a queue using it wins over an AirPrint queue for the same printer.
    static func resolveQueue(_ preferred: String) -> String? {
        let names = CUPS.printers().map(\.name)
        let matches = names.filter { $0.lowercased().contains(Printer.queueMatch) }
        guard Printer.requiresEpsonDriver else {
            return names.contains(preferred) ? preferred : matches.first
        }
        if names.contains(preferred) && Printer.queueUsesEpsonDriver(preferred) { return preferred }
        if let driver = matches.first(where: Printer.queueUsesEpsonDriver) { return driver }
        return names.contains(preferred) ? preferred : matches.first
    }

    /// Sends the PDF to CUPS with the printer's driver options baked in.
    static func submit(pdf: URL, queue: String, sheet: SheetSize, bleed: Bool,
                       mediaCode: String, copies: Int,
                       driver: DriverSettings, title: String,
                       extraOptions: [(String, String)] = []) throws -> String {
        if let problem = driver.problem(sheet: sheet, borderless: bleed) {
            throw PipelineError.failed(problem)
        }
        // An extra option replaces the driver option of the same name.
        let extraKeys = Set(extraOptions.map(\.0))
        let options = Printer.driverOptions(sheet: sheet, bleed: bleed, mediaCode: mediaCode, driver: driver)
            .filter { !extraKeys.contains($0.0) } + extraOptions

        var args = ["-d", queue, "-n", String(max(1, copies)), "-t", title]
        for (k, v) in options {
            args.append("-o")
            args.append("\(k)=\(v)")
        }
        args.append(pdf.path)

        // The same settings written as an lp command, kept in the log so a print can be repeated
        // or checked by hand. The app itself no longer runs lp.
        let cmd = "lp " + args.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
        let id: Int32
        do {
            id = try CUPS.submit(file: pdf, queue: queue, title: title, copies: copies, options: options)
        } catch {
            throw PipelineError.failed("The print system refused the job: \(error.localizedDescription)\n\(cmd)")
        }
        // "request id is" matches what lp used to print, so the history code can find the job ID.
        let text = "request id is \(queue)-\(id) (1 file(s))"
        return "Sent to \(queue): \(text)\n\(cmd)"
    }
}
