import Foundation
import AppKit
import SwiftUI
import ImageIO

// MARK: - Ink constants

enum Ink {
    /// The printer's cartridges, in the order it reports them over IPP. The two blacks are always first.
    static var names: [String] { Printer.profile.inks.map(\.name) }
    static var rgb: [(Double, Double, Double)] { Printer.profile.inks.map(\.rgb) }
    /// Brighter versions of the swatches for drawing on the dark UI (the blacks and Violet vanish otherwise).
    static var display: [(Double, Double, Double)] { Printer.profile.inks.map(\.display) }
    static var matteCodes: Set<String> { Printer.profile.matteCodes }
    static var tracksBlackSwitches: Bool { Printer.profile.tracksBlackSwitches }
    static func blackInk(forMedia code: String) -> String {
        matteCodes.contains(code) ? "Matte Black" : "Photo Black"
    }
    static let sqInPer13x19: Double = 13 * 19
}

// MARK: - Stored data

struct PrintRecord: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var title: String
    var paper: String
    var mediaCode: String
    var sheetID: String
    var mode: String
    var copies: Int
    var areaSqIn: Double      // per copy
    var coverage: Double      // rough 0...1 estimate of how dark the image is
    var jobID: String
    var blackInk: String
    var folder: String?       // history folder holding the file copy and thumbnail
    var sourceName: String?   // file name of the saved copy inside that folder
    var settings: [String: String]?
}

struct InkSnapshot: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var levels: [Int]         // one per cartridge, percent, -1 = unknown
    var source: String        // "cups" or "manual"
    var raw: String?          // printer status string at the time, kept so it can be decoded later
}

struct InkReading {
    var levels: [Int]
    var state: String
    var reasons: String
    var hasLevels: Bool { levels.contains(where: { $0 >= 0 }) }
}

struct ChannelStat: Identifiable {
    var id: Int
    var name: String
    var level: Int?
    var since: Date?
    var usedPoints: Double
    var prints: Int
    var sqIn: Double
    var sheetsLeft: Double?
}

// MARK: - Reading the printer

enum InkReader {
    private static var cachedURI: String?
    private static let wanted = ["marker-levels", "marker-names", "printer-state", "printer-state-reasons"]

    /// The printer's own network address reports real ink levels, unlike the print queue.
    /// Uses the address the print queue already has (ipp:// for an ethernet queue, or a Bonjour name).
    private static func discoverURI(queue: String) -> String? {
        guard let p = CUPS.printer(queue) else { return nil }
        return CUPS.networkURI(forDeviceURI: p.deviceURI)
    }

    private static func ask(_ uri: String) -> InkReading? {
        guard let attrs = CUPS.attributes(uri: uri, names: wanted) else { return nil }
        var levels = [Int](repeating: -1, count: Ink.names.count)
        let nums = (attrs["marker-levels"] ?? []).compactMap { Int($0) }
        for (i, n) in nums.enumerated() where i < levels.count { levels[i] = n }
        let stateNum = Int(attrs["printer-state"]?.first ?? "") ?? 0
        let state: String
        switch stateNum {
        case 3: state = "idle"
        case 4: state = "processing"
        case 5: state = "stopped"
        default: state = "unknown"
        }
        let reasons = (attrs["printer-state-reasons"] ?? []).joined(separator: ",")
        if state == "unknown" && reasons.isEmpty { return nil }
        return InkReading(levels: levels, state: state, reasons: reasons)
    }

    /// Reads supply levels straight from the printer, falling back to the print queue.
    static func read(queue: String) -> InkReading? {
        // 1. The printer's own network address (real levels)
        var r: InkReading? = cachedURI.flatMap { ask($0) }
        if r == nil {
            cachedURI = discoverURI(queue: queue)
            r = cachedURI.flatMap { ask($0) }
        }
        if let r = r, r.hasLevels { return r }

        // 2. The print queue on this Mac (usually reports -1 for every cartridge)
        return ask("ipp://localhost/printers/\(queue)") ?? r
    }
}

// MARK: - Image darkness estimate

enum Coverage {
    /// 0 = blank white, 1 = solid black. Rough proxy for how much ink a picture wants.
    static func estimate(_ image: NSImage?) -> Double {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0.3 }
        let w = 64, h = 64
        var buf = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { return 0.3 }
        let sum = buf.reduce(0) { $0 + Int($1) }
        return 1 - Double(sum) / Double(w * h * 255)
    }
}

// MARK: - Store and analytics

final class PrintStats: ObservableObject {
    static let shared = PrintStats()

    @Published var records: [PrintRecord] = []
    @Published var snapshots: [InkSnapshot] = []
    @Published var reading: InkReading?
    @Published var readNote = ""
    /// Last time the printer answered with levels, whether or not anything changed.
    @Published var lastChecked: Date?

    private let dir: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent(AppConfig.dataFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        records = load("prints.json")
        for i in records.indices { records[i].paper = PaperCatalog.currentName(records[i].paper) }
        snapshots = load("ink.json")
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.compactHistory() }
    }

    // MARK: Keeping history small

    /// How many of the newest prints keep their full-size file copy.
    static let keepFullCopies = 20
    private var compacting = false

    /// Older prints keep everything (thumbnail, settings, a reprintable copy), but the big TIFF is
    /// swapped for a high quality JPEG, which is roughly a tenth of the size. Nothing is removed from history.
    func compactHistory() {
        guard !compacting else { return }
        let newestFirst = records.sorted { $0.date > $1.date }
        let old = newestFirst.dropFirst(Self.keepFullCopies)
        let todo: [(UUID, String, String)] = old.compactMap { r in
            guard let folder = r.folder, let name = r.sourceName else { return nil }
            let ext = (name as NSString).pathExtension.lowercased()
            guard ["tif", "tiff", "png"].contains(ext) else { return nil }
            return (r.id, folder, name)
        }
        guard !todo.isEmpty else { return }
        compacting = true
        let root = Self.historyRoot.standardizedFileURL.path + "/"

        DispatchQueue.global(qos: .background).async { [weak self] in
            var changed: [UUID: String] = [:]
            let fm = FileManager.default
            for (id, folder, name) in todo {
                let dir = URL(fileURLWithPath: folder)
                let src = dir.appendingPathComponent(name)
                // Only ever touch files inside the app's own history folder.
                guard src.standardizedFileURL.path.hasPrefix(root), fm.fileExists(atPath: src.path) else { continue }
                let newName = (name as NSString).deletingPathExtension + ".jpg"
                let dst = dir.appendingPathComponent(newName)
                guard let imgSrc = CGImageSourceCreateWithURL(src as CFURL, nil),
                      let dest = CGImageDestinationCreateWithURL(dst as CFURL, "public.jpeg" as CFString, 1, nil) else { continue }
                let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
                CGImageDestinationAddImageFromSource(dest, imgSrc, 0, opts as CFDictionary)
                guard CGImageDestinationFinalize(dest),
                      let size = (try? fm.attributesOfItem(atPath: dst.path))?[.size] as? Int, size > 10_000 else {
                    try? fm.removeItem(at: dst)
                    continue
                }
                try? fm.removeItem(at: src)    // the JPEG exists and is non-empty, so the big copy can go
                changed[id] = newName
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.compacting = false
                guard !changed.isEmpty else { return }
                for i in self.records.indices {
                    if let n = changed[self.records[i].id] { self.records[i].sourceName = n }
                }
                self.store(self.records, "prints.json")
            }
        }
    }

    private func load<T: Decodable>(_ name: String) -> [T] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
              let v = try? dec.decode([T].self, from: data) else { return [] }
        return v
    }

    private func store<T: Encodable>(_ v: [T], _ name: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(v) {
            try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
    }

    // MARK: Recording

    static let historyRoot: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/\(AppConfig.historyFolder)", isDirectory: true)

    func openHistoryFolder() {
        try? FileManager.default.createDirectory(at: Self.historyRoot, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.historyRoot)
    }

    static func jpeg(_ img: NSImage, maxSide: CGFloat) -> Data? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let k = min(1, maxSide / max(w, h, 1))
        let tw = max(1, Int(w * k)), th = max(1, Int(h * k))
        guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg,
                                                             properties: [.compressionFactor: 0.85])
    }

    /// Logs a print and saves a copy of the file, a thumbnail and the settings in ~/Pictures/P900 Print History.
    func record(job: PrintJob, resultText: String, coverage: Double, mode: String,
                thumbnail: NSImage?, settings: [String: String]) {
        var jobID = ""
        if let r = resultText.range(of: "request id is ") {
            jobID = String(resultText[r.upperBound...].prefix { !$0.isWhitespace })
        }
        let area = Double(job.layout.printed.width * job.layout.printed.height) / 5184.0
        var rec = PrintRecord(date: Date(),
                              title: job.imageURL.displayName,
                              paper: job.paper.name, mediaCode: job.paper.mediaCode,
                              sheetID: job.sheet.id, mode: mode, copies: max(1, job.copies),
                              areaSqIn: area, coverage: coverage, jobID: jobID,
                              blackInk: Ink.blackInk(forMedia: job.paper.mediaCode))
        rec.settings = settings
        let source = job.imageURL
        let base = rec

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var finished = base
            let fm = FileManager.default
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HHmmss"
            let safe = base.title.replacingOccurrences(of: "/", with: "-")
            let folder = Self.historyRoot.appendingPathComponent("\(f.string(from: base.date)) \(safe)",
                                                                 isDirectory: true)
            if (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil {
                finished.folder = folder.path
                let dest = folder.appendingPathComponent(source.lastPathComponent)
                if (try? fm.copyItem(at: source, to: dest)) != nil {
                    finished.sourceName = dest.lastPathComponent
                }
                if let t = thumbnail, let data = Self.jpeg(t, maxSide: 600) {
                    try? data.write(to: folder.appendingPathComponent("thumb.jpg"))
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.records.append(finished)
                self.store(self.records, "prints.json")
                self.compactHistory()
            }
        }
    }

    /// Removes a history entry (for a job that never printed) and moves its saved copy to the Trash.
    func deleteRecord(_ id: UUID) {
        if let f = records.first(where: { $0.id == id })?.folder {
            let u = URL(fileURLWithPath: f)
            // Only ever touch folders inside the app's own history folder.
            if u.standardizedFileURL.path.hasPrefix(Self.historyRoot.standardizedFileURL.path + "/") {
                try? FileManager.default.trashItem(at: u, resultingItemURL: nil)
            }
        }
        records.removeAll { $0.id == id }
        store(records, "prints.json")
    }

    // MARK: Ink levels

    /// Never talk to the printer directly while a job is queued or printing: a second conversation
    /// with the printer at that moment is a suspect for it dropping offline.
    private static func queueIsBusy(_ queue: String) -> Bool {
        !CUPS.jobs(queue).isEmpty
    }

    func refreshInk(queue: String, retryWhenBusy: Bool = false) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            if Self.queueIsBusy(queue) {
                DispatchQueue.main.async {
                    self?.readNote = "Ink check paused while a job is printing."
                    if retryWhenBusy {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
                            self?.refreshInk(queue: queue, retryWhenBusy: true)
                        }
                    }
                }
                return
            }
            let r = InkReader.read(queue: queue)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.reading = r
                guard let r = r else {
                    self.readNote = "Could not talk to the print queue \(queue)."
                    return
                }
                if r.hasLevels {
                    self.readNote = "Levels read from the printer."
                    self.lastChecked = Date()
                    let last = self.snapshots.last
                    if last == nil || last!.levels != r.levels {
                        self.snapshots.append(InkSnapshot(date: Date(), levels: r.levels,
                                                          source: "cups", raw: r.reasons))
                        self.store(self.snapshots, "ink.json")
                    }
                } else {
                    self.readNote = "The printer is not reporting levels right now."
                }
            }
        }
    }

    /// Check again shortly after a print, in case the printer reports levels.
    func refreshAfterPrint(queue: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            self?.refreshInk(queue: queue, retryWhenBusy: true)
        }
    }

    /// Levels typed in from System Settings > Printers > Supply Levels.
    func addManual(levels: [Int], queue: String) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let raw = InkReader.read(queue: queue)?.reasons
            DispatchQueue.main.async {
                guard let self = self else { return }
                let clean = levels.map { max(-1, min(100, $0)) }
                self.snapshots.append(InkSnapshot(date: Date(), levels: clean, source: "manual", raw: raw))
                self.store(self.snapshots, "ink.json")
            }
        }
    }

    var latestLevels: [Int] {
        snapshots.last?.levels ?? [Int](repeating: -1, count: Ink.names.count)
    }

    var hasAutoLevels: Bool { reading?.hasLevels ?? false }

    // MARK: Analytics

    private func uses(_ channel: Int, _ r: PrintRecord) -> Bool {
        if channel == 0 { return r.blackInk == "Matte Black" }
        if channel == 1 { return r.blackInk == "Photo Black" }
        return true
    }

    func channelStats() -> [ChannelStat] {
        (0..<Ink.names.count).map { i in
            let snaps = snapshots
                .filter { $0.levels.count > i && $0.levels[i] >= 0 }
                .sorted { $0.date < $1.date }
            guard let last = snaps.last else {
                return ChannelStat(id: i, name: Ink.names[i], level: nil, since: nil,
                                   usedPoints: 0, prints: 0, sqIn: 0, sheetsLeft: nil)
            }
            // A jump up of more than 10 points means a fresh cartridge went in.
            var startIdx = 0
            if snaps.count > 1 {
                for k in 1..<snaps.count where snaps[k].levels[i] > snaps[k - 1].levels[i] + 10 {
                    startIdx = k
                }
            }
            let start = snaps[startIdx]
            let used = Double(start.levels[i] - last.levels[i])
            let recs = records.filter { $0.date > start.date && $0.date <= last.date && uses(i, $0) }
            let prints = recs.reduce(0) { $0 + $1.copies }
            let sq = recs.reduce(0.0) { $0 + $1.areaSqIn * Double($1.copies) }
            var left: Double? = nil
            if used >= 2, sq > 0 {
                left = Double(last.levels[i]) / (used / sq) / Ink.sqInPer13x19
            }
            return ChannelStat(id: i, name: Ink.names[i], level: last.levels[i], since: start.date,
                               usedPoints: used, prints: prints, sqIn: sq, sheetsLeft: left)
        }
    }

    var totalPrints: Int { records.reduce(0) { $0 + $1.copies } }
    var totalSqFt: Double { records.reduce(0.0) { $0 + $1.areaSqIn * Double($1.copies) } / 144 }

    var printsLast30Days: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        return records.filter { $0.date >= cutoff }.reduce(0) { $0 + $1.copies }
    }

    func counts(by key: (PrintRecord) -> String) -> [(String, Int)] {
        var d: [String: Int] = [:]
        for r in records { d[key(r), default: 0] += r.copies }
        // Ties go alphabetically. Dictionary order is random, so without this they shuffle on every redraw.
        return d.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    /// Times the printer had to change between Matte Black and Photo Black, which costs ink.
    var blackSwitches: Int {
        var n = 0
        let sorted = records.sorted { $0.date < $1.date }
        for k in 1..<max(sorted.count, 1) where sorted[k].blackInk != sorted[k - 1].blackInk { n += 1 }
        return n
    }

    func recordPDF(url: URL, paper: PaperPreset, sheet: SheetSize,
                   layout: LayoutResult?, pagesSent: Int, jobIDs: [String],
                   coverage: Double, mode: String, thumbnail: NSImage?,
                   settings: [String: String], sheets: Int? = nil) {
        guard pagesSent > 0 else { return }
        let area = layout.map { Double($0.rect.width * $0.rect.height) / 5184.0 } ?? 0
        // A zine counts each sheet as a print; other PDFs are one print of all their pages.
        var rec = PrintRecord(date: Date(),
                              title: url.displayName,
                              paper: paper.name, mediaCode: paper.mediaCode,
                              sheetID: sheet.id, mode: mode, copies: sheets ?? 1,
                              areaSqIn: sheets == nil ? area * Double(pagesSent) : area, coverage: coverage,
                              jobID: jobIDs.first ?? "",
                              blackInk: Ink.blackInk(forMedia: paper.mediaCode))
        rec.settings = settings

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var finished = rec
            let fm = FileManager.default
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HHmmss"
            let safe = rec.title.replacingOccurrences(of: "/", with: "-")
            let folder = Self.historyRoot.appendingPathComponent("\(f.string(from: rec.date)) \(safe)",
                                                                 isDirectory: true)
            if (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil {
                finished.folder = folder.path
                let dest = folder.appendingPathComponent(url.lastPathComponent)
                if (try? fm.copyItem(at: url, to: dest)) != nil {
                    finished.sourceName = dest.lastPathComponent
                }
                if let t = thumbnail, let data = Self.jpeg(t, maxSide: 600) {
                    try? data.write(to: folder.appendingPathComponent("thumb.jpg"))
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.records.append(finished)
                self.store(self.records, "prints.json")
                self.compactHistory()
            }
        }
    }
}
