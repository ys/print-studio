import CoreGraphics

// MARK: - Zine imposition
//
// Pure functions: which page goes where on which sheet, and how each page is placed on the sheet.
// No AppKit or SwiftUI, so all of it runs in `swift test`.

enum Millimeters {
    static func toPoints(_ mm: Double) -> Double { mm / 25.4 * 72 }
    static func fromPoints(_ pt: Double) -> Double { pt / 72 * 25.4 }
}

/// How a zine is laid out on the sheets.
enum ZineFormat: String, CaseIterable, Identifiable {
    /// One booklet, the sheets nested and stapled in the fold.
    case a5Saddle
    /// Booklets of a few sheets each (signatures), stacked in order and sewn.
    case a5Signatures
    /// The A6 spread twice on each A4, cut in half after printing: two zines per run.
    case a6TwoUp
    /// One A6 zine, two of its sheets on each A4 (one above the other). The printed stack is cut in half,
    /// the top pile goes on the bottom pile, and the sheets nest as one saddle-stitched booklet.
    case a6Single

    var id: String { rawValue }
    var label: String {
        switch self {
        case .a5Saddle: return "A5 saddle-stitched on A4"
        case .a5Signatures: return "A5 sewn in signatures on A4"
        case .a6TwoUp: return "A6, two per A4"
        case .a6Single: return "A6, one zine, cut and stacked"
        }
    }
    /// The page size the PDF must have (finished size, without bleed), mm, portrait.
    var pageMM: CGSize {
        switch self {
        case .a5Saddle, .a5Signatures: return CGSize(width: 148, height: 210)
        case .a6TwoUp, .a6Single: return CGSize(width: 105, height: 148)
        }
    }
    /// Finished sizes looked for inside an even bleed when the PDF has no TrimBox: the format's, then
    /// the larger A sizes, which are scaled down to it.
    var knownTrimSizes: [CGSize] {
        let a = [CGSize(width: 105, height: 148), CGSize(width: 148, height: 210),
                 CGSize(width: 210, height: 297), CGSize(width: 297, height: 420)]
        return ([pageMM] + a.filter { $0.width > pageMM.width })
            .map { CGSize(width: Millimeters.toPoints(Double($0.width)), height: Millimeters.toPoints(Double($0.height))) }
    }

    /// A finished page the zine can print: the format's size (±0.5 mm), or larger with the same
    /// proportions, scaled down to it (an A5 zine printed at A6 is 71%).
    func accepts(trim: CGSize) -> Bool {
        let tol = Millimeters.toPoints(0.5)
        let w = Double(trim.width), h = Double(trim.height)
        let pw = Double(pageSize.width), ph = Double(pageSize.height)
        if abs(w - pw) <= tol && abs(h - ph) <= tol { return true }
        return w > pw && h > ph && abs(w / h - pw / ph) <= 0.01 * pw / ph
    }
    var pageName: String {
        switch self {
        case .a5Saddle, .a5Signatures: return "A5"
        case .a6TwoUp, .a6Single: return "A6"
        }
    }
    /// The sheet it prints on (a SheetSize id), fed portrait.
    var sheetID: String { "a4" }
    /// The sheet size, mm, portrait.
    var sheetMM: CGSize { CGSize(width: 210, height: 297) }
    /// Zine pages per sheet, both sides together, in one copy.
    var pagesPerSheet: Int { 4 }
    /// Copies of the zine each sheet makes.
    var copiesPerSheet: Int { self == .a6TwoUp ? 2 : 1 }
    /// Halves of the A4 that each carry a sheet of the zine: two for A6, one for A5.
    var halvesPerSheet: Int { foldAcross ? 1 : 2 }
    /// The spread lies across the sheet with the fold across its middle (A5), or upright with the fold
    /// down the middle and a cut across it (A6).
    var foldAcross: Bool { self != .a6TwoUp && self != .a6Single }
    var usesSignatures: Bool { self == .a5Signatures }

    var pageSize: CGSize {
        CGSize(width: Millimeters.toPoints(Double(pageMM.width)), height: Millimeters.toPoints(Double(pageMM.height)))
    }
}

/// One side of a sheet: the left and right page of the spread, as page numbers of the padded zine (from 1).
struct ZineSide: Equatable {
    var left: Int
    var right: Int
}

struct ZineSheet: Equatable {
    var front: ZineSide
    var back: ZineSide
    /// The signature the sheet belongs to, from 1. A saddle-stitched zine is one signature.
    var signature = 1
    /// Where the sheet nests in its signature: 0 is the outside sheet.
    var nest = 0
    /// Sheets in its signature.
    var nestCount = 1

    /// Creep compensation for this sheet: none on the outside sheet, all of it on the centre sheet.
    func creepShift(total: Double) -> Double {
        nestCount > 1 ? total * Double(nest) / Double(nestCount - 1) : 0
    }
}

/// The left or right page of a spread.
enum ZineSlot: CaseIterable { case left, right }

enum ZineImposition {
    /// The page count rounded up to a whole number of sheets.
    static func paddedCount(_ n: Int, format: ZineFormat = .a5Saddle) -> Int {
        let k = format.pagesPerSheet
        return n <= 0 ? 0 : (n + k - 1) / k * k
    }

    /// Where each page of the padded zine comes from: a page of the PDF, or nil for an added blank page.
    /// Blank pages go before the back cover, so the last page of the PDF stays the back of the zine.
    static func padding(sourcePages n: Int, format: ZineFormat = .a5Saddle) -> [Int?] {
        let total = paddedCount(n, format: format)
        let pages: [Int?] = (0..<max(n, 0)).map { Optional($0 + 1) }
        guard total > n else { return pages }
        let blanks = [Int?](repeating: nil, count: total - n)
        if n < 2 { return pages + blanks }
        return Array(pages.dropLast()) + blanks + [pages.last!]
    }

    /// The positions in the padded zine that are blank, from 1.
    static func blankPositions(sourcePages n: Int, format: ZineFormat = .a5Saddle) -> [Int] {
        padding(sourcePages: n, format: format).enumerated().compactMap { $0.element == nil ? $0.offset + 1 : nil }
    }

    /// Saddle stitch: the sheets nest inside each other and fold in the middle.
    /// Sheet i (from 0): front N-2i | 2i+1, back 2i+2 | N-2i-1. `offset` numbers the pages from offset + 1.
    static func saddleStitch(pageCount n: Int, offset: Int = 0, signature: Int = 1) -> [ZineSheet] {
        guard n > 0, n % 4 == 0 else { return [] }
        let count = n / 4
        return (0..<count).map { i in
            ZineSheet(front: ZineSide(left: offset + n - 2 * i, right: offset + 2 * i + 1),
                      back: ZineSide(left: offset + 2 * i + 2, right: offset + n - 2 * i - 1),
                      signature: signature, nest: i, nestCount: count)
        }
    }

    /// Sheets in each signature: `perSignature` each, the last one taking what is left over.
    static func signatureSizes(sheets: Int, perSignature: Int) -> [Int] {
        guard sheets > 0 else { return [] }
        let k = max(perSignature, 1)
        var sizes = [Int](repeating: k, count: sheets / k)
        if sheets % k > 0 { sizes.append(sheets % k) }
        return sizes
    }

    /// Signatures: each a small saddle-stitched booklet of consecutive pages, printed in order.
    static func signatures(pageCount n: Int, sheetsPerSignature: Int) -> [ZineSheet] {
        guard n > 0, n % 4 == 0 else { return [] }
        var offset = 0
        var out: [ZineSheet] = []
        for (i, size) in signatureSizes(sheets: n / 4, perSignature: sheetsPerSignature).enumerated() {
            out += saddleStitch(pageCount: size * 4, offset: offset, signature: i + 1)
            offset += size * 4
        }
        return out
    }

    static func sheets(pageCount n: Int, format: ZineFormat, sheetsPerSignature: Int = 4) -> [ZineSheet] {
        switch format {
        case .a5Saddle, .a6TwoUp, .a6Single: return saddleStitch(pageCount: n)
        case .a5Signatures: return signatures(pageCount: n, sheetsPerSignature: sheetsPerSignature)
        }
    }

    /// What each printed sheet carries, per half (top first; A5 has one). A6 two per A4 has the same
    /// zine sheet on both halves. A6 cut and stacked has zine sheet k on top and k + half the count below,
    /// so cutting the stack and putting the top pile on the bottom one gives the zine's sheets in order.
    /// With an odd count the bottom of the last sheet is empty (nil).
    static func printSheets(_ sheets: [ZineSheet], format: ZineFormat) -> [[ZineSheet?]] {
        switch format {
        case .a5Saddle, .a5Signatures: return sheets.map { [$0] }
        case .a6TwoUp: return sheets.map { [$0, $0] }
        case .a6Single:
            let half = (sheets.count + 1) / 2
            return (0..<half).map { k in [sheets[k], k + half < sheets.count ? sheets[k + half] : nil] }
        }
    }
}

// MARK: - Placing pages on the sheet

/// Bleed the source page has beyond its trim on each edge, points, as the page is seen (upright).
struct ZineBleed: Equatable {
    var left: Double = 0
    var right: Double = 0
    var top: Double = 0
    var bottom: Double = 0

    static let none = ZineBleed()
    static func uniform(_ b: Double) -> ZineBleed { ZineBleed(left: b, right: b, top: b, bottom: b) }
    var smallest: Double { min(left, right, top, bottom) }
    func scaled(_ k: Double) -> ZineBleed { ZineBleed(left: left * k, right: right * k, top: top * k, bottom: bottom * k) }
}

/// Where one page lands on an imposed sheet.
struct ZinePlacement: Equatable {
    /// Maps the upright page (trim at 0,0 with the page's width and height) to imposed page coordinates.
    var transform: CGAffineTransform
    /// The finished page on the imposed page.
    var trim: CGRect
    /// What of the page is drawn, with bleed on the outer edges only.
    var clip: CGRect
}

/// The sheet the pages are imposed on, and how much of it the printer can reach.
struct ZineSheetGeometry {
    /// The paper, points, portrait.
    var paper: CGSize
    /// The imposed PDF page, in paper coordinates. Borderless: the borderless canvas (the paper, or a bit
    /// larger where the driver wants that). Otherwise the area inside the printer's margins.
    var area: CGRect
    var borderless: Bool
    /// The back of the sheet drawn turned 180°, for stacks flipped on their long edge.
    var backTurned: Bool
    /// Finished page size, points, portrait.
    var page: CGSize
    /// The spread turned across the sheet (A5), or upright twice, one above the other (A6).
    var foldAcross = true

    /// Geometry for a format on a printer sheet. `extra` is how far the borderless canvas reaches past
    /// the paper on each side; `bottomMargin` is extra room the feed needs at the bottom (rear slot).
    static func make(format: ZineFormat, paper: CGSize, margin: Double, extra: Double, bottomMargin: Double,
                     borderless: Bool, backTurned: Bool) -> ZineSheetGeometry {
        let area: CGRect
        if borderless {
            area = CGRect(x: -extra, y: -extra, width: Double(paper.width) + 2 * extra, height: Double(paper.height) + 2 * extra)
        } else {
            // Same printable area LayoutEngine uses for a portrait page.
            let bottom = margin + max(bottomMargin - margin, 0)
            area = CGRect(x: margin, y: bottom,
                          width: max(Double(paper.width) - 2 * margin, 1),
                          height: max(Double(paper.height) - bottom - margin, 1))
        }
        return ZineSheetGeometry(paper: paper, area: area, borderless: borderless, backTurned: backTurned,
                                 page: format.pageSize, foldAcross: format.foldAcross)
    }

    /// Scale applied to the pages: 1 borderless, otherwise small enough for the pages to fit inside the
    /// margins with the fold (and the A6 cut) kept at the middle of the paper.
    var scale: Double {
        if borderless { return 1 }
        let midY = Double(paper.height) / 2, midX = Double(paper.width) / 2
        let halfH = min(midY - Double(area.minY), Double(area.maxY) - midY)
        if foldAcross {
            // The spread is turned 90°: a page's height runs across the sheet, its width along it.
            return min(1, Double(area.width) / Double(page.height), halfH / Double(page.width))
        }
        let halfW = min(midX - Double(area.minX), Double(area.maxX) - midX)
        return min(1, halfW / Double(page.width), halfH / Double(page.height))
    }

    /// A5: the spread is turned a quarter turn left onto the portrait sheet: the left page in the bottom
    /// half, the right page in the top half, page tops toward the sheet's left edge. The two pages meet at
    /// the fold, the middle of the paper.
    /// A6: the spread stands upright, left page left, fold down the middle; copy 0 in the top half, copy 1
    /// in the bottom half, meeting at the cut.
    /// A back turned 180° is turned about the middle of the paper. `creep` moves the page that far toward
    /// the fold; what passes the fold is cut off.
    func placement(_ slot: ZineSlot, back: Bool, bleed: ZineBleed, copy: Int = 0, creep: Double = 0) -> ZinePlacement {
        let s = scale
        let pw = Double(page.width), ph = Double(page.height)
        let midY = Double(paper.height) / 2, midX = Double(paper.width) / 2
        var t: CGAffineTransform
        if foldAcross {
            let cx = borderless ? midX : Double(area.midX)
            let tx = cx + s * ph / 2
            let ty = slot == .left ? midY - s * pw : midY
            t = CGAffineTransform(scaleX: CGFloat(s), y: CGFloat(s))
                .concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0))   // quarter turn left
                .concatenating(CGAffineTransform(translationX: CGFloat(tx), y: CGFloat(ty)))
        } else {
            let tx = slot == .left ? midX - s * pw : midX
            let ty = copy == 0 ? midY : midY - s * ph
            t = CGAffineTransform(scaleX: CGFloat(s), y: CGFloat(s))
                .concatenating(CGAffineTransform(translationX: CGFloat(tx), y: CGFloat(ty)))
        }
        if back && backTurned {
            t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: paper.width, ty: paper.height))
        }
        // From paper coordinates to the imposed page, whose origin is the corner of `area`.
        t = t.concatenating(CGAffineTransform(translationX: -area.minX, y: -area.minY))

        // Bleed on the outer edges only: never at the fold (right of a left page, left of a right page),
        // nor at the A6 cut.
        let use = borderless ? bleed : .none
        let l = slot == .left ? use.left : 0
        let r = slot == .right ? use.right : 0
        let top = foldAcross || copy == 0 ? use.top : 0
        let bottom = foldAcross || copy != 0 ? use.bottom : 0
        let upright = CGRect(x: -l, y: -bottom, width: pw + l + r, height: ph + bottom + top)
        let pageBox = CGRect(x: 0, y: 0, width: area.width, height: area.height)
        let trim = CGRect(x: 0, y: 0, width: pw, height: ph).applying(t).standardized
        let clip = upright.applying(t).standardized.intersection(pageBox)
        let shift = slot == .left ? creep : -creep
        let drawn = creep == 0 ? t : CGAffineTransform(translationX: CGFloat(shift), y: 0).concatenating(t)
        return ZinePlacement(transform: drawn, trim: trim, clip: clip)
    }
}
