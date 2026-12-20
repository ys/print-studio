import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One imposed sheet for the preview, with where each page number goes (fractions of the side, from
/// the top left). The numbers are drawn on screen only, never printed.
struct ZineSheetPreview: Identifiable {
    struct Label { var text: String; var rect: CGRect }
    var id: Int { index }
    var index: Int
    /// The signature and the sheet's place in it, for zines sewn in signatures.
    var signature = 1
    var nest = 0
    /// The zine's own sheets printed on this one (A6 cut and stacked), from 1.
    var carries: [Int] = []
    var front: NSImage?
    var back: NSImage?
    var frontLabels: [Label]
    var backLabels: [Label]
}

/// Zine mode: the PDF, its checks, the imposed sheets and the three print steps. Paper, feed, quality,
/// color and the queue are AppState's, shared with photo mode.
final class ZineState: ObservableObject {
    static let shared = ZineState()

    /// Photo | Zine. Only ever true when the app was built with --zine.
    @Published var active = false { didSet { app.zinePapers = active } }
    @Published var sourceURL: URL?
    @Published var report: ZineReport?
    @Published var format: ZineFormat = ZineFormat(rawValue: UserDefaults.standard.string(forKey: "zineFormat") ?? "") ?? .a5Saddle {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "zineFormat"); rebuild() }
    }
    /// Sheets in each signature, for a zine sewn in signatures.
    @Published var sheetsPerSignature: Int = max(1, UserDefaults.standard.object(forKey: "zineSheetsPerSignature") as? Int ?? 4) {
        didSet { UserDefaults.standard.set(sheetsPerSignature, forKey: "zineSheetsPerSignature"); rebuild() }
    }
    /// Creep compensation at the centre sheet, mm. 0 for thin zines.
    @Published var creepMM: Double = UserDefaults.standard.object(forKey: "zineCreepMM") as? Double ?? 0 {
        didSet { UserDefaults.standard.set(creepMM, forKey: "zineCreepMM"); rebuild() }
    }
    @Published var borderless: Bool = UserDefaults.standard.object(forKey: "zineBorderless") as? Bool ?? true {
        didSet { UserDefaults.standard.set(borderless, forKey: "zineBorderless"); rebuild() }
    }
    /// Pages of the PDF that have color in them, from 1. Empty when the whole zine is black and white;
    /// nil while it is being checked.
    @Published var colorPages: [Int]?
    /// Print with Epson's black and white photo mode. Only offered, and only used, when every page is
    /// black and white: the driver does not make color pages gray, it prints them with wrong colors.
    @Published var blackAndWhite = false
    var canPrintBlackAndWhite: Bool { colorPages?.isEmpty == true }
    /// Pad to whole sheets with blank pages before the back cover.
    @Published var addBlanks = false { didSet { rebuild() } }
    /// Each copy is a full run of the zine.
    @Published var copies = 1
    @Published var sheets: [ZineSheetPreview] = []
    @Published var imposedURL: URL?
    @Published var building = false
    /// Backs print first, fronts last. True once the backs (or the test sheet's back) went out this session.
    @Published var backsSent = false
    @Published var testBackSent = false
    /// Backs and fronts print sheets fromSheet through toSheet, to finish a run or redo part of it.
    /// Both go from toSheet down to fromSheet.
    @Published var fromSheet = 1
    @Published var toSheet = Int.max
    /// The range clamped to the sheets there are.
    var sheetRange: ClosedRange<Int> {
        let n = max(sheetCount, 1)
        let lo = min(max(fromSheet, 1), n)
        return lo...min(max(toSheet, lo), n)
    }
    @Published var busy = false
    @Published var progress: String?
    let stop = StopFlag()
    private var generation = 0

    private var app: AppState { AppState.shared }

    /// Photo mode's driver settings, with the zine's own black and white: photo mode's black and white
    /// never carries over, it sent color zines through the driver's Black and White Photo mode.
    /// Toning and tone are photo mode's.
    var driverSettings: DriverSettings {
        var d = app.driverSettings
        d.blackAndWhite = blackAndWhite && canPrintBlackAndWhite
            ? BlackAndWhite(toning: app.bwToning, tone: app.bwTone) : nil
        return d
    }

    var sheet: SheetSize? { SheetSize.all.first { $0.id == format.sheetID } }

    // MARK: Two-sided

    /// The side printed second drawn turned 180°. Set in Settings > Printer; Same way unless changed there.
    var backTurned: Bool {
        get { UserDefaults.standard.bool(forKey: "zineBackSideTurned") }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: "zineBackSideTurned")
            rebuild()
        }
    }

    // MARK: Loading

    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.pdf]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { load(url: u) }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let u = item as? URL { url = u }
            if let url = url { DispatchQueue.main.async { self.load(url: url) } }
        }
        return true
    }

    func load(url: URL) {
        guard url.pathExtension.lowercased() == "pdf" else {
            app.logLine("Zine mode prints PDFs. \(url.lastPathComponent) isn't one.")
            return
        }
        sourceURL = url
        blackAndWhite = false
        colorPages = nil
        checkColor(url)
        fromSheet = 1
        toSheet = Int.max
        backsSent = false
        testBackSent = false
        addBlanks = false   // rebuilds
        app.logLine("Zine: loaded \(url.lastPathComponent).")
    }

    /// Looks at every page for color, off the main thread, the way photo mode checks a photo.
    private func checkColor(_ url: URL) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var color: [Int] = []
            if let doc = PDFPages.open(url) {
                for p in 1...doc.numberOfPages {
                    let mono = autoreleasepool {
                        doc.page(at: p).flatMap { PDFPages.renderPreview($0, maxSide: 256) }.map(MonoCheck.isMonochrome) ?? false
                    }
                    if !mono { color.append(p) }
                }
            }
            DispatchQueue.main.async {
                guard let self = self, self.sourceURL == url else { return }
                self.colorPages = color
                if color.isEmpty { self.app.logLine("Zine: every page is black and white.") }
            }
        }
    }

    func close() {
        generation += 1
        sourceURL = nil
        colorPages = nil
        blackAndWhite = false
        report = nil
        sheets = []
        imposedURL = nil
        backsSent = false
        testBackSent = false
    }

    // MARK: Imposing

    func geometry() -> ZineSheetGeometry? {
        guard let sh = sheet else { return nil }
        return ZineSheetGeometry.make(format: format, paper: CGSize(width: sh.paperW, height: sh.paperH),
                                      margin: sh.margin, extra: Printer.borderlessExtra,
                                      bottomMargin: driverSettings.bottomMargin,
                                      borderless: borderless, backTurned: backTurned)
    }

    /// Checks the PDF again and rebuilds the imposed sheets and their preview, off the main thread.
    func rebuild() {
        guard let url = sourceURL, let geo = geometry() else { return }
        generation += 1
        let gen = generation
        let format = self.format, borderless = self.borderless, addBlanks = self.addBlanks
        let perSignature = self.sheetsPerSignature, creep = Millimeters.toPoints(self.creepMM)
        let name = url.displayName
        building = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = ZineValidation.validate(url: url, format: format, borderless: borderless, addBlanks: addBlanks,
                                                 sheetsPerSignature: perSignature)
            var previews: [ZineSheetPreview] = []
            var imposed: URL?
            var failure: String?
            if !report.hasErrors, let doc = PDFPages.open(url) {
                let job = ZineJob(format: format, geometry: geo,
                                  padding: ZineImposition.padding(sourcePages: report.pageCount, format: format),
                                  sheetsPerSignature: perSignature, creep: creep)
                do {
                    let dir = FileManager.default.temporaryDirectory
                        .appendingPathComponent(AppConfig.dataFolder, isDirectory: true)
                        .appendingPathComponent("Zine", isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let out = dir.appendingPathComponent("\(name.replacingOccurrences(of: "/", with: "-")) imposed.pdf")
                    try ZineBuilder.build(source: doc, job: job, to: out)
                    imposed = out
                    previews = Self.previews(imposed: out, job: job)
                } catch {
                    failure = error.localizedDescription
                }
            }
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                self.building = false
                self.report = report
                self.sheets = previews
                self.imposedURL = imposed
                for n in report.notes { self.app.logLine("Zine: " + n) }
                if let f = failure { self.app.logLine("Zine: could not impose the PDF. \(f)") }
            }
        }
    }

    private static func previews(imposed: URL, job: ZineJob) -> [ZineSheetPreview] {
        guard let doc = PDFPages.open(imposed) else { return [] }
        let area = job.geometry.area.size
        func labels(_ halves: [ZineSheet?], back: Bool) -> [ZineSheetPreview.Label] {
            halves.enumerated().flatMap { copy, half -> [ZineSheetPreview.Label] in
                guard let sheet = half else { return [] }
                let side = back ? sheet.back : sheet.front
                return ZineSlot.allCases.map { slot in
                    let pos = slot == .left ? side.left : side.right
                    let r = job.geometry.placement(slot, back: back, bleed: .none, copy: copy).trim
                    let text = job.sourcePage(pos).map(String.init) ?? "blank"
                    // PDF y runs up, the screen's down.
                    return ZineSheetPreview.Label(text: text, rect: CGRect(x: r.minX / area.width, y: 1 - r.maxY / area.height,
                                                                           width: r.width / area.width, height: r.height / area.height))
                }
            }
        }
        let all = job.sheets
        return job.printSheets.enumerated().map { i, halves in
            func img(_ n: Int) -> NSImage? {
                doc.page(at: n).flatMap { PDFPages.renderPreview($0, maxSide: 700) }.map { NSImage(cgImage: $0, size: .zero) }
            }
            let s = halves.first.flatMap { $0 } ?? all[0]
            // The zine's sheets on this one, from 1, for cut and stacked.
            let carried = job.format == .a6Single
                ? halves.compactMap { h in h.flatMap { x in all.firstIndex(of: x).map { $0 + 1 } } } : []
            return ZineSheetPreview(index: i + 1, signature: s.signature, nest: s.nest, carries: carried,
                                    front: img(2 * i + 1), back: img(2 * i + 2),
                                    frontLabels: labels(halves, back: false), backLabels: labels(halves, back: true))
        }
    }

    // MARK: Printing

    /// In the order they print: the back of each sheet first, then its front.
    enum Pass {
        case testBack, testFront, backs, fronts
        var label: String {
            switch self {
            case .testBack: return "test sheet back"
            case .testFront: return "test sheet front"
            case .backs: return "backs"
            case .fronts: return "fronts"
            }
        }
    }

    var canPrint: Bool {
        imposedURL != nil && report?.hasErrors == false && !busy && !app.isBusy && !building
            && app.selectedPaper != nil && problem == nil
    }

    /// Why the sheet, feed and borderless setting can't print together, or nil.
    var problem: String? {
        guard let sh = sheet else { return "This printer has no \(format.sheetID.uppercased()) size." }
        return driverSettings.problem(sheet: sh, borderless: borderless)
    }

    /// "Media: Premium Glossy · Best · Rear feeder · borderless"
    var driverLine: String {
        let d = driverSettings
        var parts = ["Media: " + (app.selectedPaper.map { Printer.mediaName($0.mediaCode) } ?? "none")]
        parts.append(d.quality.label)
        if !Printer.feeds.isEmpty { parts.append("Feed: " + d.feed.label) }
        if d.blackAndWhite != nil { parts.append(Printer.blackAndWhiteName) }
        parts.append(borderless ? "borderless" : "with margins")
        return parts.joined(separator: " · ")
    }

    var sheetCount: Int { sheets.count }

    func print(_ pass: Pass) {
        guard canPrint, let imposed = imposedURL, let paper = app.selectedPaper, let sh = sheet,
              let source = sourceURL else { return }
        guard let found = Spooler.resolveQueue(app.queue) else {
            app.logLine("No \(Printer.model) print queue found. Add the printer in System Settings > Printers & Scanners using the Epson driver, then try again.")
            return
        }
        if found != app.queue {
            app.logLine("Print queue \"\(app.queue)\" was not found, using \"\(found)\" instead.")
            app.queue = found
        }
        let count = sheetCount * 2
        let pages: [Int]
        switch pass {
        case .testBack: pages = [2]
        case .testFront: pages = [1]
        case .backs, .fronts:
            // Imposed page 2k-1 is the front of sheet k, 2k its back. Both passes print the last sheet
            // first, so it ends at the bottom of the stack and, after the fronts, the cover is on top.
            let range = sheetRange
            let all = PageSelection.pages(text: "", count: count, filter: pass == .fronts ? .odd : .even,
                                          reverse: true).pages ?? []
            pages = all.filter { range.contains(($0 + 1) / 2) }
        }
        let isTest = pass == .testBack || pass == .testFront
        let runCopies = isTest ? 1 : max(1, copies)
        let driver = driverSettings
        let settings = LayoutSettings(mode: borderless ? .bleed : .fit, orientation: .portrait, border: 0,
                                      customScale: 1, hAlign: .center, vAlign: .middle, half: .top,
                                      cropMarks: false, halfSize: 0, bottomMargin: driver.bottomMargin)
        let job = PDFPrintJob(url: imposed, pages: pages, settings: settings, sheet: sh, paper: paper,
                              intent: app.intent, blackPoint: app.blackPoint,
                              tagWithPaperProfile: app.tagWithPaperProfile, queue: app.queue, copies: runCopies,
                              driver: driver, tone: Tone(),
                              // The whole pass in one job. The ET-8550 driver prints a job last page first
                              // (and ignores outputorder), so the pages are written last first for it.
                              batchSize: max(pages.count, 1),
                              reverseInJob: Printer.queuePrintsLastPageFirst(app.queue))
        let q = app.queue
        var extra = ["zine": format.rawValue, "zinePass": "\(pass)"]
        if format.usesSignatures { extra["zineSheetsPerSignature"] = "\(sheetsPerSignature)" }
        if creepMM > 0 { extra["zineCreepMM"] = ZineValidation.fmt(creepMM) }
        if driver.blackAndWhite != nil { extra["zineBlackAndWhite"] = "1" }
        let snapshot = app.currentSettings().merging(extra) { $1 }
        let thumb = sheets.first?.front
        let sheetsPrinted = pass == .backs ? pages.count * runCopies : (pass == .testBack ? 1 : 0)
        stop.set(false)
        busy = true
        app.logLine("Zine: printing \(pass.label) of \(source.lastPathComponent) (\(pages.count) side\(pages.count == 1 ? "" : "s")\(runCopies > 1 ? ", \(runCopies) copies" : "")). \(driverLine).")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            switch Spooler.preflight(queue: q) {
            case .ok: break
            case .offline(let msg):
                DispatchQueue.main.async { self?.busy = false; self?.app.logLine(msg) }
                return
            case .queued(let n):
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.app.logLine("\(n) job\(n == 1 ? " is" : "s are") already in the print queue, so nothing new was sent. Wait for it to finish, or use Cancel all jobs.")
                }
                return
            }
            do {
                let stop = self?.stop ?? StopFlag()
                let out = try job.run(dryRun: false,
                                      progress: { msg in DispatchQueue.main.async { self?.progress = msg } },
                                      shouldStop: { stop.isSet })
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.busy = false
                    self.progress = nil
                    self.app.logLine(out.text)
                    guard out.pagesSent > 0 else { return }
                    switch pass {
                    case .testBack:
                        self.testBackSent = true
                        self.app.logLine("Zine: " + self.flipInstruction(test: true))
                    case .backs:
                        self.backsSent = true
                        self.app.logLine("Zine: " + self.flipInstruction(test: false))
                    case .testFront, .fronts:
                        break
                    }
                    if sheetsPrinted > 0 {
                        PrintStats.shared.recordPDF(url: source, paper: paper, sheet: sh, layout: out.firstLayout,
                                                    pagesSent: out.pagesSent, jobIDs: out.jobIDs, coverage: Coverage.estimate(thumb),
                                                    mode: "zine", thumbnail: thumb, settings: snapshot,
                                                    sheets: sheetsPrinted)
                    }
                    PrintStats.shared.refreshAfterPrint(queue: self.app.queue)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.progress = nil
                    self?.app.logLine("Error: \(error.localizedDescription)")
                }
            }
        }
    }

    func stopPrinting() {
        stop.set(true)
        app.logLine("Stopping after the current sheet…")
    }

    /// How to put the printed stack back in for the other side.
    /// The back lines up when the sheet is turned over on its long edge (like a book page) for A5 turned
    /// 180° or A6 the same way, and on its short edge (top to bottom) otherwise.
    var flipsOnLongEdge: Bool { backTurned == format.foldAcross }

    func flipInstruction(test: Bool) -> String {
        Self.flipInstruction(test: test, longEdge: flipsOnLongEdge)
    }

    static func flipInstruction(test: Bool, longEdge: Bool = true) -> String {
        let what = test ? "the sheet out" : "the stack out without changing its order"
        if longEdge {
            return "Take \(what), turn it over left to right, like a book page, and load it in the same feed with the blank side where the printed side was. The edge that went in first goes in first again."
        }
        return "Take \(what), turn it over top to bottom, and load it in the same feed with the blank side where the printed side was. The edge that went in first now goes in last."
    }
}
