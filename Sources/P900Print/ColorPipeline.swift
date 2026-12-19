import Foundation
import CoreGraphics
import ImageIO
import CLcms2

enum PipelineError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .failed(let m): return m
        }
    }
}

enum ColorPipeline {
    /// macOS's sRGB profile written to a file once, for Little CMS. The black and white photo mode sends
    /// sRGB: the driver makes the black and white itself, so the paper profile isn't used.
    static let sRGBProfileURL: URL? = {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB), let data = cs.copyICCData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(AppConfig.dataFolder, isDirectory: true)
            .appendingPathComponent("sRGB.icc")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? (data as Data).write(to: url)) != nil ? url : nil
    }()

    /// Where the image is converted to for this job: the paper profile, or sRGB in black and white mode.
    static func target(paper: PaperPreset, driver: DriverSettings) throws -> URL {
        guard driver.blackAndWhite != nil else { return paper.url }
        guard let url = sRGBProfileURL else { throw PipelineError.failed("Could not write the sRGB profile.") }
        return url
    }

    /// The log line that says what the image was converted to.
    static func describe(paper: PaperPreset, intent: Intent, blackPoint: Bool, driver: DriverSettings) -> String {
        if let bw = driver.blackAndWhite {
            return "Sent as sRGB for \(Printer.blackAndWhiteName): \(bw.toning.label) toning, \(bw.tone.label) tone, on \(Printer.mediaName(paper.mediaCode))."
        }
        return "Converted to \(paper.name), \(intent.label)\(blackPoint ? ", black point compensation" : "")."
    }

    /// Resamples the image to targetW x targetH, converts it from its own profile to the
    /// paper profile (with the chosen intent and black point compensation), and returns
    /// an 8-bit image ready to embed in the PDF.
    static func convert(url: URL,
                        targetW: Int,
                        targetH: Int,
                        paperProfile: URL,
                        intent: Intent,
                        blackPoint: Bool,
                        tagWithPaperProfile: Bool,
                        tone: Tone = Tone()) throws -> (image: CGImage, notes: [String]) {
        var notes: [String] = []

        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw PipelineError.failed("Could not read \(url.lastPathComponent).")
        }

        let workingCS: CGColorSpace
        let iccData: Data
        if let cs = full.colorSpace, cs.model == .rgb, let cf = cs.copyICCData() {
            workingCS = cs
            iccData = cf as Data
        } else {
            guard let srgb = CGColorSpace(name: CGColorSpace.sRGB), let cf = srgb.copyICCData() else {
                throw PipelineError.failed("Could not create a fallback sRGB profile.")
            }
            workingCS = srgb
            iccData = cf as Data
            notes.append("Image has no RGB profile, treated as sRGB.")
        }

        return try process(workingCS: workingCS, iccData: iccData, notes: notes,
                           targetW: targetW, targetH: targetH,
                           paperProfile: paperProfile, intent: intent, blackPoint: blackPoint,
                           tagWithPaperProfile: tagWithPaperProfile, tone: tone) { ctx, _ in
            let area = CGRect(x: 0, y: 0, width: targetW, height: targetH)
            // A see-through image goes on paper white. Without this the empty buffer shows through,
            // and transparent areas would print solid black.
            if ![.none, .noneSkipLast, .noneSkipFirst].contains(full.alphaInfo) {
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(area)
            }
            ctx.draw(full, in: area)
        }
    }

    /// Draws a PDF page into sRGB for a driver that manages color itself (EPSON Standard). No paper
    /// conversion; the result is untagged so macOS passes the sRGB values to the driver unchanged.
    static func renderPDFPageForDriver(_ page: CGPDFPage, targetW: Int, targetH: Int) throws -> CGImage {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: targetW, height: targetH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw PipelineError.failed("Could not allocate the image buffer (\(targetW) x \(targetH)).")
        }
        ctx.interpolationQuality = .high
        PDFPages.draw(page, in: ctx, width: targetW, height: targetH)
        guard let img = ctx.makeImage(), let device = img.copy(colorSpace: CGColorSpaceCreateDeviceRGB()) else {
            throw PipelineError.failed("Could not build the page image.")
        }
        return device
    }

    /// Draws a PDF page into Adobe RGB, then converts it to the paper profile.
    static func convertPDFPage(_ page: CGPDFPage,
                               targetW: Int,
                               targetH: Int,
                               paperProfile: URL,
                               intent: Intent,
                               blackPoint: Bool,
                               tagWithPaperProfile: Bool,
                               tone: Tone = Tone()) throws -> (image: CGImage, notes: [String]) {
        guard let cs = PDFPages.workingSpace, let cfData = cs.copyICCData() else {
            throw PipelineError.failed("Could not create Adobe RGB working space.")
        }
        return try process(workingCS: cs, iccData: cfData as Data, notes: [],
                           targetW: targetW, targetH: targetH,
                           paperProfile: paperProfile, intent: intent, blackPoint: blackPoint,
                           tagWithPaperProfile: tagWithPaperProfile, tone: tone) { ctx, _ in
            PDFPages.draw(page, in: ctx, width: targetW, height: targetH)
        }
    }

    // Shared second half: allocates the working buffer, calls the draw closure, applies tone,
    // runs the Little CMS conversion, and wraps the result as a CGImage.
    private static func process(workingCS: CGColorSpace,
                                iccData: Data,
                                notes inNotes: [String],
                                targetW: Int,
                                targetH: Int,
                                paperProfile: URL,
                                intent: Intent,
                                blackPoint: Bool,
                                tagWithPaperProfile: Bool,
                                tone: Tone,
                                draw: (CGContext, Int) -> Void) throws -> (image: CGImage, notes: [String]) {
        var notes = inNotes

        // Resample in the source/working space, keeping 16 bits when macOS allows it.
        func makeContext(bits: Int) -> CGContext? {
            var info = CGImageAlphaInfo.noneSkipLast.rawValue
            if bits == 16 { info |= CGBitmapInfo.byteOrder16Little.rawValue }
            return CGContext(data: nil, width: targetW, height: targetH,
                             bitsPerComponent: bits, bytesPerRow: 0,
                             space: workingCS, bitmapInfo: info)
        }
        var bits = 16
        var ctxOpt = makeContext(bits: 16)
        if ctxOpt == nil {
            bits = 8
            ctxOpt = makeContext(bits: 8)
            notes.append("16-bit working buffer was not available, used 8-bit.")
        }
        guard let ctx = ctxOpt, let srcPtr = ctx.data else {
            throw PipelineError.failed("Could not allocate the image buffer (\(targetW) x \(targetH)).")
        }
        ctx.interpolationQuality = .high
        draw(ctx, bits)
        Tone.apply(tone, data: srcPtr, bits: bits, width: targetW, height: targetH, stride: ctx.bytesPerRow)

        // Convert to the paper profile.
        let srcStride = ctx.bytesPerRow
        let dstStride = targetW * 4
        guard let out = NSMutableData(length: dstStride * targetH) else {
            throw PipelineError.failed("Could not allocate the output buffer.")
        }
        var errBuf = [CChar](repeating: 0, count: 256)
        let errLen = errBuf.count
        let rc: Int32 = iccData.withUnsafeBytes { raw in
            paperProfile.path.withCString { path in
                p900_convert(raw.baseAddress, UInt32(raw.count), path,
                             Int32(intent.cmsCode), blackPoint ? 1 : 0,
                             srcPtr, Int32(bits), srcStride,
                             out.mutableBytes, dstStride,
                             UInt32(targetW), UInt32(targetH),
                             &errBuf, errLen)
            }
        }
        if rc != 0 {
            throw PipelineError.failed(String(cString: errBuf))
        }

        // Tag the result so the PDF knows these numbers are already in paper space.
        var destCS = CGColorSpaceCreateDeviceRGB()
        if tagWithPaperProfile {
            if let d = try? Data(contentsOf: paperProfile), let cs = CGColorSpace(iccData: d as CFData) {
                destCS = cs
            } else {
                notes.append("macOS would not accept the paper profile as a PDF color space, embedded as Device RGB.")
            }
        }

        guard let provider = CGDataProvider(data: out as CFData),
              let image = CGImage(width: targetW, height: targetH,
                                  bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: dstStride, space: destCS,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else {
            throw PipelineError.failed("Could not build the converted image.")
        }
        return (image, notes)
    }
}
