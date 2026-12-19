import CoreGraphics

// MARK: - Zine imposition
//
// Pure functions: which page goes where on which sheet, and how each page is placed on the sheet.
// No AppKit or SwiftUI, so all of it runs in `swift test`.

enum Millimeters {
    static func toPoints(_ mm: Double) -> Double { mm / 25.4 * 72 }
    static func fromPoints(_ pt: Double) -> Double { pt / 72 * 25.4 }
}

/// How a zine is laid out on the sheets. v1 has one; signatures and A6 come later.
enum ZineFormat: String, CaseIterable, Identifiable {
    case a5Saddle

    var id: String { rawValue }
    var label: String {
        switch self {
        case .a5Saddle: return "A5 saddle-stitched on A4"
        }
    }
    /// The page size the PDF must have (finished size, without bleed), mm, portrait.
    var pageMM: CGSize {
        switch self {
        case .a5Saddle: return CGSize(width: 148, height: 210)
        }
    }
    var pageName: String {
        switch self {
        case .a5Saddle: return "A5"
        }
    }
    /// The sheet it prints on (a SheetSize id), fed portrait.
    var sheetID: String {
        switch self {
        case .a5Saddle: return "a4"
        }
    }
    /// The sheet size, mm, portrait.
    var sheetMM: CGSize {
        switch self {
        case .a5Saddle: return CGSize(width: 210, height: 297)
        }
    }
    /// Zine pages per sheet, both sides together.
    var pagesPerSheet: Int { 4 }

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
    /// Sheet i (from 0): front N-2i | 2i+1, back 2i+2 | N-2i-1.
    static func saddleStitch(pageCount n: Int) -> [ZineSheet] {
        guard n > 0, n % 4 == 0 else { return [] }
        return (0..<(n / 4)).map { i in
            ZineSheet(front: ZineSide(left: n - 2 * i, right: 2 * i + 1),
                      back: ZineSide(left: 2 * i + 2, right: n - 2 * i - 1))
        }
    }

    static func sheets(pageCount n: Int, format: ZineFormat) -> [ZineSheet] {
        switch format {
        case .a5Saddle: return saddleStitch(pageCount: n)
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
                                 page: format.pageSize)
    }

    /// Scale applied to the pages: 1 borderless, otherwise small enough for both halves to fit inside the
    /// margins with the fold kept at the middle of the paper.
    var scale: Double {
        if borderless { return 1 }
        let mid = Double(paper.height) / 2
        let half = min(mid - Double(area.minY), Double(area.maxY) - mid)
        // The spread is turned 90°: a page's height runs across the sheet, its width along it.
        return min(1, Double(area.width) / Double(page.height), half / Double(page.width))
    }

    /// The spread is turned a quarter turn left onto the portrait sheet: the left page in the bottom half,
    /// the right page in the top half, page tops toward the sheet's left edge. The two pages meet at the
    /// fold, the middle of the paper. A back turned 180° swaps the halves and points the tops right.
    func placement(_ slot: ZineSlot, back: Bool, bleed: ZineBleed) -> ZinePlacement {
        let s = scale
        let pw = Double(page.width), ph = Double(page.height)
        let mid = Double(paper.height) / 2
        let cx = borderless ? Double(paper.width) / 2 : Double(area.midX)
        let tx = cx + s * ph / 2
        let ty = slot == .left ? mid - s * pw : mid
        var t = CGAffineTransform(scaleX: CGFloat(s), y: CGFloat(s))
            .concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0))   // quarter turn left
            .concatenating(CGAffineTransform(translationX: CGFloat(tx), y: CGFloat(ty)))
        if back && backTurned {
            t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: paper.width, ty: paper.height))
        }
        // From paper coordinates to the imposed page, whose origin is the corner of `area`.
        t = t.concatenating(CGAffineTransform(translationX: -area.minX, y: -area.minY))

        // Bleed on the outer edges only: the spine edge (right of a left page, left of a right page) never.
        let use = borderless ? bleed : .none
        let l = slot == .left ? use.left : 0
        let r = slot == .right ? use.right : 0
        let upright = CGRect(x: -l, y: -use.bottom, width: pw + l + r, height: ph + use.bottom + use.top)
        let pageBox = CGRect(x: 0, y: 0, width: area.width, height: area.height)
        let trim = CGRect(x: 0, y: 0, width: pw, height: ph).applying(t).standardized
        let clip = upright.applying(t).standardized.intersection(pageBox)
        return ZinePlacement(transform: t, trim: trim, clip: clip)
    }
}
