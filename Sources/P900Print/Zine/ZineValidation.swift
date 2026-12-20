import Foundation
import CoreGraphics

// MARK: - Checking a zine PDF before it is imposed
//
// Pure CoreGraphics, so it runs in `swift test`. Errors block printing, warnings don't.

struct ZineCheck: Identifiable, Equatable {
    enum Level: Int, Comparable {
        case ok, warning, error
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    enum Kind: String {
        case open, pageCount, mixedSizes, wrongSize, noBleed, lowResolution, colorSpace, fonts, producer,
             imposed, summary
    }
    var level: Level
    var kind: Kind
    var message: String
    var id: String { kind.rawValue + message }
}

struct ZineReport {
    var checks: [ZineCheck] = []
    var pageCount = 0
    /// Blank pages needed to reach a whole number of sheets.
    var blanksNeeded = 0
    /// Smallest bleed found on any page, mm.
    var bleedMM: Double = 0
    /// How much the pages are scaled down to the format: 1 at the format's size.
    var scale: Double = 1
    /// Lines for the log: what could not be checked, and why.
    var notes: [String] = []

    var hasErrors: Bool { checks.contains { $0.level == .error } }
    var errors: [ZineCheck] { checks.filter { $0.level == .error } }
    var warnings: [ZineCheck] { checks.filter { $0.level == .warning } }
    func has(_ kind: ZineCheck.Kind, _ level: ZineCheck.Level? = nil) -> Bool {
        checks.contains { $0.kind == kind && (level == nil || $0.level == level) }
    }
}

enum ZineValidation {
    /// Below this, an image is soft at print size.
    static let lowPPI: Double = 240
    /// Size tolerance, mm.
    static let toleranceMM: Double = 0.5

    static func validate(url: URL, format: ZineFormat, borderless: Bool, addBlanks: Bool = false,
                         sheetsPerSignature: Int = 4) -> ZineReport {
        guard let doc = CGPDFDocument(url as CFURL) else {
            return ZineReport(checks: [ZineCheck(level: .error, kind: .open, message: "This file can't be opened as a PDF.")])
        }
        return validate(document: doc, format: format, borderless: borderless, addBlanks: addBlanks,
                        sheetsPerSignature: sheetsPerSignature)
    }

    static func validate(document doc: CGPDFDocument, format: ZineFormat, borderless: Bool,
                         addBlanks: Bool = false, sheetsPerSignature: Int = 4) -> ZineReport {
        var r = ZineReport()
        guard doc.isUnlocked else {
            r.checks.append(ZineCheck(level: .error, kind: .open, message: "This PDF is password protected. Export an unlocked copy."))
            return r
        }
        let n = doc.numberOfPages
        r.pageCount = n
        guard n > 0 else {
            r.checks.append(ZineCheck(level: .error, kind: .open, message: "This PDF has no pages."))
            return r
        }

        // Page count
        let padded = ZineImposition.paddedCount(n, format: format)
        r.blanksNeeded = padded - n
        if r.blanksNeeded > 0 {
            let where_ = blankDescription(sourcePages: n, format: format)
            if addBlanks {
                r.checks.append(ZineCheck(level: .warning, kind: .pageCount,
                                          message: "\(n) pages: \(where_)"))
            } else {
                r.checks.append(ZineCheck(level: .error, kind: .pageCount,
                                          message: "\(n) pages, not a multiple of \(format.pagesPerSheet). Add \(r.blanksNeeded) blank page\(r.blanksNeeded == 1 ? "" : "s") before the back cover?"))
            }
        }

        // Sizes, trim and bleed
        let pages = (1...n).compactMap { doc.page(at: $0) }
        let sources = pages.map { ZineSourcePage($0, format: format) }
        let want = format.pageSize
        let tol = CGFloat(Millimeters.toPoints(toleranceMM))
        func close(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol }
        func mm(_ s: CGSize) -> String {
            "\(fmt(Millimeters.fromPoints(Double(s.width)))) × \(fmt(Millimeters.fromPoints(Double(s.height)))) mm"
        }

        if let first = sources.first,
           let odd = sources.enumerated().first(where: { !close($0.element.size, first.size) }) {
            r.checks.append(ZineCheck(level: .error, kind: .mixedSizes,
                                      message: "Pages are different sizes: page 1 is \(mm(first.size)), page \(odd.offset + 1) is \(mm(odd.element.size))."))
        }
        if let bad = sources.enumerated().first(where: { !format.accepts(trim: $0.element.trimSize) }) {
            r.checks.append(ZineCheck(level: .error, kind: .wrongSize,
                                      message: "Page \(bad.offset + 1) is \(mm(bad.element.size)). \(format.pageName) is \(mm(want)), with or without bleed. A larger page with the same proportions is scaled down."))
        }
        // Pages larger than the format, with its proportions, are scaled down to it.
        if let first = sources.first, !close(first.trimSize, want), format.accepts(trim: first.trimSize) {
            r.scale = first.fit(to: want)
            r.notes.append("\(mm(first.trimSize)) pages, scaled to \(format.pageName) (\(Int((r.scale * 100).rounded()))%).")
        }
        if let first = sources.first, looksImposed(first.size, format: format) {
            r.checks.append(ZineCheck(level: .warning, kind: .imposed,
                                      message: "This PDF looks imposed already (\(mm(first.size)) pages). Export single pages."))
        }
        r.bleedMM = Millimeters.fromPoints(sources.map { $0.bleed.smallest * $0.fit(to: want) }.min() ?? 0)
        if borderless && r.bleedMM < 0.25 {
            r.checks.append(ZineCheck(level: .warning, kind: .noBleed,
                                      message: "No bleed found. Borderless edges may show thin white lines. Export with 3 mm bleed."))
        }

        // Producer
        if let producer = infoString(doc, "Producer"), producer.contains("Quartz PDFContext") {
            r.checks.append(ZineCheck(level: .warning, kind: .producer,
                                      message: "Made by the macOS print dialog. Export from Affinity with File > Export > PDF, with bleed, instead of printing to PDF."))
        }

        // Images and fonts
        var lowPages: [(page: Int, ppi: Int)] = []
        var cmyk = Set<Int>(), untagged = Set<Int>(), unembedded = Set<String>()
        for (i, page) in pages.enumerated() {
            let p = i + 1
            let scan = ContentScan.scan(page)
            if !scan.complete {
                r.notes.append("Page \(p): could not read the page's drawing, so its image resolution was not checked.")
            }
            if let low = scan.images.map(\.ppi).min(), low < lowPPI {
                lowPages.append((p, Int(low.rounded())))
            }
            if scan.images.contains(where: { $0.color == .cmyk }) { cmyk.insert(p) }
            if scan.images.contains(where: { $0.color == .untaggedRGB }) { untagged.insert(p) }
            unembedded.formUnion(scan.unembeddedFonts)
        }
        if !lowPages.isEmpty {
            let list = lowPages.prefix(4).map { "page \($0.page) (\($0.ppi) ppi)" }.joined(separator: ", ")
            let more = lowPages.count > 4 ? " and \(lowPages.count - 4) more" : ""
            r.checks.append(ZineCheck(level: .warning, kind: .lowResolution,
                                      message: "Images under \(Int(lowPPI)) ppi at print size: \(list)\(more)."))
        }
        if !cmyk.isEmpty {
            r.checks.append(ZineCheck(level: .warning, kind: .colorSpace,
                                      message: "CMYK images on \(pageList(cmyk)). Export in RGB for the best color."))
        }
        if !untagged.isEmpty {
            r.checks.append(ZineCheck(level: .warning, kind: .colorSpace,
                                      message: "Images without a color profile on \(pageList(untagged)). They print as sRGB."))
        }
        if !unembedded.isEmpty {
            let names = unembedded.sorted().prefix(3).joined(separator: ", ")
            r.checks.append(ZineCheck(level: .warning, kind: .fonts,
                                      message: "Fonts not embedded: \(names)\(unembedded.count > 3 ? "…" : ""). Text may print in another font."))
        }

        if !r.hasErrors {
            let sheets = ZineImposition.printSheets(ZineImposition.sheets(pageCount: padded, format: format,
                                                                          sheetsPerSignature: sheetsPerSignature),
                                                    format: format).count
            var line = "\(n) pages \(format.pageName)\(r.scale < 0.99 ? " (scaled to \(Int((r.scale * 100).rounded()))%)" : ""), \(sheets) sheet\(sheets == 1 ? "" : "s")"
            if format.usesSignatures {
                line += " " + signatureSummary(sheets: sheets, perSignature: sheetsPerSignature)
            }
            if format.copiesPerSheet > 1 { line += ", \(format.copiesPerSheet) zines per run" }
            if format == .a6Single { line += ", 2 zine sheets on each" }
            if r.bleedMM >= 0.25 { line += ", \(fmt(r.bleedMM)) mm bleed" }
            r.checks.insert(ZineCheck(level: .ok, kind: .summary, message: line + "."), at: 0)
        }
        return r
    }

    /// "2 blank pages go before the back cover: pages 22–23 are blank, page 22 moves to 24."
    static func blankDescription(sourcePages n: Int, format: ZineFormat) -> String {
        let blanks = ZineImposition.blankPositions(sourcePages: n, format: format)
        guard let a = blanks.first, let b = blanks.last else { return "" }
        let range = a == b ? "page \(a) is blank" : "pages \(a)–\(b) are blank"
        let total = ZineImposition.paddedCount(n, format: format)
        if n < 2 { return "\(blanks.count) blank page\(blanks.count == 1 ? "" : "s") at the end: \(range)." }
        return "\(blanks.count) blank page\(blanks.count == 1 ? "" : "s") before the back cover: \(range), page \(n) moves to \(total)."
    }

    /// "in 3 signatures (4, 4, 3 sheets)"
    static func signatureSummary(sheets: Int, perSignature: Int) -> String {
        let sizes = ZineImposition.signatureSizes(sheets: sheets, perSignature: perSignature)
        if sizes.count == 1 { return "in 1 signature" }
        let list = Set(sizes).count == 1 ? "\(sizes[0]) sheets each" : sizes.map(String.init).joined(separator: ", ") + " sheets"
        return "in \(sizes.count) signatures (\(list))"
    }

    /// A4 either way, or two format pages side by side.
    static func looksImposed(_ size: CGSize, format: ZineFormat) -> Bool {
        let tol = Millimeters.toPoints(2)
        let w = Double(size.width), h = Double(size.height)
        let sheetW = Millimeters.toPoints(Double(format.sheetMM.width)), sheetH = Millimeters.toPoints(Double(format.sheetMM.height))
        let pw = Double(format.pageSize.width), ph = Double(format.pageSize.height)
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= tol }
        let sheet = (near(w, sheetW) && near(h, sheetH)) || (near(w, sheetH) && near(h, sheetW))
        // A spread, with or without up to 5 mm of bleed.
        let bleed = Millimeters.toPoints(5)
        let spread = w >= 2 * pw - tol && w <= 2 * pw + 2 * bleed + tol && h >= ph - tol && h <= ph + 2 * bleed + tol
        return sheet || spread
    }

    static func fmt(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    static func pageList(_ pages: Set<Int>) -> String {
        let s = pages.sorted()
        let shown = s.prefix(5).map(String.init).joined(separator: ", ")
        return (s.count == 1 ? "page " : "pages ") + shown + (s.count > 5 ? "…" : "")
    }

    static func infoString(_ doc: CGPDFDocument, _ key: String) -> String? {
        guard let info = doc.info else { return nil }
        var str: CGPDFStringRef?
        guard CGPDFDictionaryGetString(info, key, &str), let s = str else { return nil }
        return CGPDFStringCopyTextString(s) as String?
    }
}

// MARK: - Reading a page's drawing

/// Walks a page's content stream with CGPDFScanner, following the transform, to find the images it
/// draws, the size each is drawn at, and the fonts it uses.
final class ContentScan {
    enum ImageColor { case tagged, untaggedRGB, cmyk, gray, other }
    struct Image { var ppi: Double; var color: ImageColor }

    private(set) var images: [Image] = []
    private(set) var unembeddedFonts = Set<String>()
    private(set) var complete = true

    private var ctm = CGAffineTransform.identity
    private var stack: [CGAffineTransform] = []
    private var streams: [CGPDFContentStreamRef] = []
    private var depth = 0
    private var seenForms = Set<UnsafeRawPointer>()

    static func scan(_ page: CGPDFPage) -> ContentScan {
        let s = ContentScan()
        let cs = CGPDFContentStreamCreateWithPage(page)
        s.run(cs)
        if let dict = page.dictionary { s.checkFonts(resources: resources(of: dict)) }
        return s
    }

    private static func resources(of dict: CGPDFDictionaryRef) -> CGPDFDictionaryRef? {
        var res: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dict, "Resources", &res) ? res : nil
    }

    private func run(_ cs: CGPDFContentStreamRef) {
        guard let table = CGPDFOperatorTableCreate() else { complete = false; return }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            guard let me = ContentScan.me(info) else { return }
            me.stack.append(me.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            guard let me = ContentScan.me(info) else { return }
            if let t = me.stack.popLast() { me.ctm = t }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let me = ContentScan.me(info) else { return }
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() {
                guard CGPDFScannerPopNumber(scanner, &v[i]) else { return }
            }
            let m = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            me.ctm = m.concatenating(me.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let me = ContentScan.me(info) else { return }
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let n = name else { return }
            me.drawObject(named: n, scanner: scanner)
        }
        CGPDFOperatorTableSetCallback(table, "BI") { _, info in
            // Inline images are small (icons, masks); they are not counted.
            _ = info
        }
        streams.append(cs)
        let scanner = CGPDFScannerCreate(cs, table, Unmanaged.passUnretained(self).toOpaque())
        if !CGPDFScannerScan(scanner) { complete = false }
        streams.removeLast()
    }

    private static func me(_ info: UnsafeMutableRawPointer?) -> ContentScan? {
        guard let info = info else { return nil }
        return Unmanaged<ContentScan>.fromOpaque(info).takeUnretainedValue()
    }

    private func drawObject(named name: UnsafePointer<CChar>, scanner: CGPDFScannerRef) {
        let cs = CGPDFScannerGetContentStream(scanner)
        guard let obj = CGPDFContentStreamGetResource(cs, "XObject", name) else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(obj, .stream, &stream), let st = stream,
              let dict = CGPDFStreamGetDictionary(st) else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let sub = subtype else { return }
        switch String(cString: sub) {
        case "Image":
            var w: CGPDFInteger = 0, h: CGPDFInteger = 0
            guard CGPDFDictionaryGetInteger(dict, "Width", &w), CGPDFDictionaryGetInteger(dict, "Height", &h) else { return }
            // The image fills the unit square; the transform gives the size it is drawn at, in points.
            let drawnW = hypot(Double(ctm.a), Double(ctm.b)), drawnH = hypot(Double(ctm.c), Double(ctm.d))
            guard drawnW > 1, drawnH > 1 else { return }
            let ppi = min(Double(w) / (drawnW / 72), Double(h) / (drawnH / 72))
            images.append(Image(ppi: ppi, color: Self.color(of: dict)))
        case "Form":
            guard depth < 8 else { complete = false; return }
            let key = unsafeBitCast(st, to: UnsafeRawPointer.self)
            var m = CGAffineTransform.identity
            var arr: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(dict, "Matrix", &arr), let a = arr, CGPDFArrayGetCount(a) == 6 {
                var v = [CGPDFReal](repeating: 0, count: 6)
                for i in 0..<6 { _ = CGPDFArrayGetNumber(a, i, &v[i]) }
                m = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            }
            var res: CGPDFDictionaryRef?
            _ = CGPDFDictionaryGetDictionary(dict, "Resources", &res)
            if let r = res, !seenForms.contains(key) { checkFonts(resources: r) }
            seenForms.insert(key)
            let saved = ctm
            stack.append(ctm)
            ctm = m.concatenating(ctm)
            depth += 1
            let inner = CGPDFContentStreamCreateWithStream(st, res ?? dict, cs)
            run(inner)
            depth -= 1
            ctm = saved
            _ = stack.popLast()
        default:
            break
        }
    }

    /// Image color: tagged (ICC with 3 or 1 components, Lab, CalRGB), untagged RGB, CMYK.
    private static func color(of dict: CGPDFDictionaryRef) -> ImageColor {
        var obj: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dict, "ColorSpace", &obj), let o = obj else {
            // Image masks and JPX images carry no color space here.
            return .other
        }
        var name: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(o, .name, &name), let n = name {
            switch String(cString: n) {
            case "DeviceRGB": return .untaggedRGB
            case "DeviceCMYK": return .cmyk
            case "DeviceGray": return .gray
            default: return .other
            }
        }
        var arr: CGPDFArrayRef?
        if CGPDFObjectGetValue(o, .array, &arr), let a = arr {
            var first: UnsafePointer<CChar>?
            guard CGPDFArrayGetName(a, 0, &first), let f = first else { return .other }
            switch String(cString: f) {
            case "ICCBased":
                var st: CGPDFStreamRef?
                if CGPDFArrayGetStream(a, 1, &st), let s = st, let d = CGPDFStreamGetDictionary(s) {
                    var comps: CGPDFInteger = 0
                    if CGPDFDictionaryGetInteger(d, "N", &comps), comps == 4 { return .cmyk }
                }
                return .tagged
            case "CalRGB", "Lab", "CalGray": return .tagged
            case "DeviceN", "Separation": return .cmyk
            case "Indexed":
                var base: UnsafePointer<CChar>?
                if CGPDFArrayGetName(a, 1, &base), let b = base {
                    switch String(cString: b) {
                    case "DeviceRGB": return .untaggedRGB
                    case "DeviceCMYK": return .cmyk
                    default: return .other
                    }
                }
                return .tagged
            default: return .other
            }
        }
        return .other
    }

    private func checkFonts(resources: CGPDFDictionaryRef?) {
        guard let res = resources else { return }
        var fonts: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(res, "Font", &fonts), let f = fonts else { return }
        CGPDFDictionaryApplyBlock(f, { _, value, info in
            guard let me = ContentScan.me(info) else { return true }
            var font: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(value, .dictionary, &font), let fd = font else { return true }
            if let name = ContentScan.unembeddedName(fd) { me.unembeddedFonts.insert(name) }
            return true
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    /// The font's name when its file isn't in the PDF, or nil when it is (or can't need one: Type 3).
    private static func unembeddedName(_ font: CGPDFDictionaryRef) -> String? {
        var subtype: UnsafePointer<CChar>?
        _ = CGPDFDictionaryGetName(font, "Subtype", &subtype)
        let sub = subtype.map { String(cString: $0) } ?? ""
        if sub == "Type3" { return nil }
        var target = font
        if sub == "Type0" {
            var desc: CGPDFArrayRef?
            var d0: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetArray(font, "DescendantFonts", &desc), let a = desc,
                  CGPDFArrayGetDictionary(a, 0, &d0), let d = d0 else { return nil }
            target = d
        }
        var base: UnsafePointer<CChar>?
        _ = CGPDFDictionaryGetName(font, "BaseFont", &base)
        let name = base.map { String(cString: $0) } ?? "Unnamed font"
        var descriptor: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(target, "FontDescriptor", &descriptor), let d = descriptor else {
            // The standard 14 fonts have no descriptor and are never embedded.
            return name
        }
        var file: CGPDFStreamRef?
        for key in ["FontFile", "FontFile2", "FontFile3"] where CGPDFDictionaryGetStream(d, key, &file) {
            return nil
        }
        return name
    }
}
