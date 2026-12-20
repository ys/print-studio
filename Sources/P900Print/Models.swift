import Foundation
import CoreGraphics

// MARK: - Simple enums

enum LayoutMode: String, CaseIterable, Identifiable {
    case fit, fill, bleed, custom, half
    var id: String { rawValue }
    /// The layout buttons. Full bleed is Fill with Borderless on, so it has no button of its own.
    static let choices: [LayoutMode] = [.fit, .fill, .custom, .half]
    /// The button that shows as selected.
    var choice: LayoutMode { self == .bleed ? .fill : self }
    var label: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .bleed: return "Full bleed"
        case .custom: return "Custom"
        case .half: return "Half sheet"
        }
    }
}

enum PaperOrientation: String, CaseIterable, Identifiable {
    case auto, portrait, landscape
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

enum Intent: String, CaseIterable, Identifiable {
    case relative, perceptual, saturation, absolute
    var id: String { rawValue }
    var label: String {
        switch self {
        case .relative: return "Relative Colorimetric"
        case .perceptual: return "Perceptual"
        case .saturation: return "Saturation"
        case .absolute: return "Absolute Colorimetric"
        }
    }
    /// Little CMS intent codes.
    var cmsCode: Int {
        switch self {
        case .perceptual: return 0
        case .relative: return 1
        case .saturation: return 2
        case .absolute: return 3
        }
    }
}

enum HAlign: String, CaseIterable, Identifiable {
    case left, center, right
    var id: String { rawValue }
    var label: String {
        switch self {
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }
    var factor: Double {
        switch self {
        case .left: return 0
        case .center: return 0.5
        case .right: return 1
        }
    }
}

enum VAlign: String, CaseIterable, Identifiable {
    case top, middle, bottom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .top: return "Top"
        case .middle: return "Middle"
        case .bottom: return "Bottom"
        }
    }
    /// Page coordinates have the origin at the bottom, so top is 1.
    var factor: Double {
        switch self {
        case .top: return 1
        case .middle: return 0.5
        case .bottom: return 0
        }
    }
}

enum HalfPosition: String, CaseIterable, Identifiable {
    case top, bottom, left, right
    var id: String { rawValue }
    var label: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

// MARK: - Crop marks

enum CropMarks {
    static let baseOffset: Double = 4.5     // gap between the image corner and the mark, points
    static let baseLength: Double = 18      // length of each mark, points

    /// How far the marks reach out from the trim corner, points. `scale` comes from the sheet size.
    static func extent(scale: Double) -> Double { (baseOffset + baseLength) * scale }

    /// Eight short line segments, two at every corner of the image, outside the image.
    static func segments(for r: CGRect, scale: Double = 1) -> [(CGPoint, CGPoint)] {
        let o = CGFloat(baseOffset * scale)
        let l = CGFloat(baseLength * scale)
        var segs: [(CGPoint, CGPoint)] = []
        for (cx, dx) in [(r.minX, CGFloat(-1)), (r.maxX, CGFloat(1))] {
            for (cy, dy) in [(r.minY, CGFloat(-1)), (r.maxY, CGFloat(1))] {
                segs.append((CGPoint(x: cx + dx * o, y: cy), CGPoint(x: cx + dx * (o + l), y: cy)))
                segs.append((CGPoint(x: cx, y: cy + dy * o), CGPoint(x: cx, y: cy + dy * (o + l))))
            }
        }
        return segs
    }
}

// MARK: - Layout

struct LayoutResult {
    var canvasW: Double     // physical page sent to the printer (portrait), points
    var canvasH: Double
    var pageW: Double       // the page as you hold it (swapped when landscape)
    var pageH: Double
    var landscape: Bool
    var bleed: Bool
    var margin: Double
    var rect: CGRect        // where the image goes, in page coordinates, origin bottom-left
    var trim: CGRect        // the image plus its white border; crop marks sit at the corners of this
    var otherCell: CGRect?  // the free half in half-sheet mode
    var cropMarks: Bool
    var markScale: Double   // crop mark size for this sheet
    var halfMaxLong: Double? = nil  // half-sheet mode: longest photo edge that fits the half, points
    var autoBorderless = false      // Custom reaching the paper's edge, printed borderless to get there
    var overflow = false            // Custom past the printable area on a sheet or feed with no borderless
    var clip: CGRect? = nil         // Fill, and Custom with Keep ratio off: the window the photo is cropped to; the photo itself spills past it

    /// The part of the photo that ends up on paper.
    var printed: CGRect { clip ?? rect }
}

enum LayoutEngine {
    /// Largest white border, inches (about 5 cm), enough for a mat-style white edge.
    static let maxBorderInches: Double = 2
    /// Gap kept between the two prints in half-sheet mode, points.
    static let halfGap: Double = 36            // 0.5 in

    /// Gap between the two prints when crop marks are on: room for both prints' marks, never under 0.5 in.
    static func halfGapWithMarks(markScale: Double) -> Double {
        max(halfGap, 2 * CropMarks.extent(scale: markScale) + 12)
    }

    static func compute(sheet: SheetSize,
                        mode: LayoutMode,
                        orientation: PaperOrientation,
                        pixels: CGSize,
                        dpi: Double,
                        borderInches: Double,
                        customScale: Double,
                        hAlign: HAlign,
                        vAlign: VAlign,
                        half: HalfPosition,
                        cropMarks: Bool,
                        halfLongInches: Double = 0,
                        bottomMargin: Double = 0,
                        crop: CGPoint? = nil,
                        customFrame: CGSize? = nil) -> LayoutResult {
        // Fill: where the photo sits in its window, 0...1 across and up (0.5 = centered, x 0 keeps the
        // left edge, y 1 keeps the top). Set by dragging the photo; nil follows the alignment buttons.
        let cropX = crop.map { min(max(Double($0.x), 0), 1) } ?? hAlign.factor
        let cropY = crop.map { min(max(Double($0.y), 0), 1) } ?? vAlign.factor
        let pw = max(Double(pixels.width), 1)
        let ph = max(Double(pixels.height), 1)
        let aspect = pw / ph
        let useDPI = dpi > 1 ? dpi : 300

        let landscape: Bool
        switch orientation {
        case .auto: landscape = (mode == .half) ? false : (pw >= ph)
        case .portrait: landscape = false
        case .landscape: landscape = true
        }

        let bleed = (mode == .bleed)
        let marks = cropMarks && !bleed
        let markInset = marks ? CropMarks.extent(scale: sheet.markScale) : 0

        let canvasW = bleed ? sheet.bleedW : sheet.paperW
        let canvasH = bleed ? sheet.bleedH : sheet.paperH
        let pageW = landscape ? canvasH : canvasW
        let pageH = landscape ? canvasW : canvasH

        // Printable area inside margin m. A feed that needs more room at the bottom of the sheet (the
        // ET-8550 rear slot needs 20 mm) gets it there. The sheet is fed portrait, so the canvas bottom
        // is the page's left edge when the page is turned for landscape.
        let extra = bleed ? 0 : max(bottomMargin - sheet.margin, 0)
        func printable(_ m: Double) -> CGRect {
            let left = m + (landscape ? extra : 0)
            let bottom = m + (landscape ? 0 : extra)
            return CGRect(x: left, y: bottom,
                          width: max(pageW - left - m, 1), height: max(pageH - bottom - m, 1))
        }

        var rect: CGRect
        var other: CGRect? = nil
        var halfMaxLong: Double? = nil
        var clip: CGRect? = nil
        let b = bleed ? 0 : min(max(borderInches, 0), maxBorderInches) * 72   // white border around the photo, points

        // Fit and Fill without crop marks: the border is the white edge from the paper's edge to the photo,
        // what you see on the finished print. It can't be narrower than the driver's margin.
        // With crop marks it is the white around the photo up to the cut, inside the marks.
        let fromEdge = !marks && (mode == .fit || mode == .fill)
        let photoInset = fromEdge ? max(sheet.margin, b) : sheet.margin + markInset + b

        switch mode {
        case .fit:
            let avail = printable(photoInset)
            var w = Double(avail.width)
            var h = w / aspect
            if h > Double(avail.height) {
                h = Double(avail.height)
                w = h * aspect
            }
            rect = place(w, h, in: avail, hAlign: hAlign, vAlign: vAlign)

        case .fill:
            // Like full bleed, but the photo covers the area inside the margins and border instead of the
            // whole sheet. The alignment picks which part is kept: Left keeps the left edge, and so on.
            let window = printable(photoInset)
            var w = Double(window.width)
            var h = w / aspect
            if h < Double(window.height) {
                h = Double(window.height)
                w = h * aspect
            }
            let x = Double(window.minX) + (Double(window.width) - w) * cropX
            let y = Double(window.minY) + (Double(window.height) - h) * cropY
            rect = CGRect(x: x, y: y, width: w, height: h)
            clip = window

        case .bleed:
            // Fill, borderless: the photo covers the whole page, and the alignment picks the crop.
            var w = pageW
            var h = w / aspect
            if h < pageH {
                h = pageH
                w = h * aspect
            }
            rect = CGRect(x: (pageW - w) * cropX, y: (pageH - h) * cropY, width: w, height: h)

        case .custom:
            let m = sheet.margin + markInset
            // Not clamped to 1 like the others: a negative size lets place() center an oversized photo as before.
            let avail = extra > 0 ? printable(m) : CGRect(x: m, y: m, width: pageW - 2 * m, height: pageH - 2 * m)
            if let f = customFrame, f.width > 0, f.height > 0 {
                // Keep ratio off: the frame is the size typed in, and the photo covers it like Fill.
                // The alignment places the frame on the sheet; dragging picks the part kept (centered until then).
                let fw = Double(f.width) * 72
                let fh = Double(f.height) * 72
                let window = place(fw + 2 * b, fh + 2 * b, in: avail, hAlign: hAlign, vAlign: vAlign)
                    .insetBy(dx: CGFloat(b), dy: CGFloat(b))
                var w = fw
                var h = w / aspect
                if h < fh {
                    h = fh
                    w = h * aspect
                }
                let cx = crop.map { min(max(Double($0.x), 0), 1) } ?? 0.5
                let cy = crop.map { min(max(Double($0.y), 0), 1) } ?? 0.5
                rect = CGRect(x: Double(window.minX) + (fw - w) * cx, y: Double(window.minY) + (fh - h) * cy,
                              width: w, height: h)
                clip = window
            } else {
                let w = pw / useDPI * 72 * max(customScale, 0.01)
                let h = ph / useDPI * 72 * max(customScale, 0.01)
                let t = place(w + 2 * b, h + 2 * b, in: avail, hAlign: hAlign, vAlign: vAlign)
                rect = t.insetBy(dx: CGFloat(b), dy: CGFloat(b))
            }

        case .half:
            let gap = marks ? halfGapWithMarks(markScale: sheet.markScale) : halfGap
            let area = printable(sheet.margin + markInset)
            let cellH = max((Double(area.height) - gap) / 2, 1)
            let cellW = max((Double(area.width) - gap) / 2, 1)
            let cell: CGRect
            var ha = HAlign.center
            var va = VAlign.middle
            switch half {
            case .top:
                cell = CGRect(x: area.minX, y: area.maxY - cellH, width: area.width, height: cellH)
                other = CGRect(x: area.minX, y: area.minY, width: area.width, height: cellH)
                va = .top
            case .bottom:
                cell = CGRect(x: area.minX, y: area.minY, width: area.width, height: cellH)
                other = CGRect(x: area.minX, y: area.maxY - cellH, width: area.width, height: cellH)
                va = .bottom
            case .left:
                cell = CGRect(x: area.minX, y: area.minY, width: cellW, height: area.height)
                other = CGRect(x: area.maxX - cellW, y: area.minY, width: cellW, height: area.height)
                ha = .left
            case .right:
                cell = CGRect(x: area.maxX - cellW, y: area.minY, width: cellW, height: area.height)
                other = CGRect(x: area.minX, y: area.minY, width: cellW, height: area.height)
                ha = .right
            }
            let inner = cell.insetBy(dx: CGFloat(b), dy: CGFloat(b))
            var w = Double(inner.width)
            var h = w / aspect
            if h > Double(inner.height) {
                h = Double(inner.height)
                w = h * aspect
            }
            // 0 fills the half. A chosen size sets the photo's long edge, never bigger than the half holds.
            halfMaxLong = max(w, h)
            if halfLongInches > 0 {
                let k = min(halfLongInches * 72 / max(w, h), 1)
                w *= k
                h *= k
            }
            rect = place(w, h, in: inner, hAlign: ha, vAlign: va)
        }

        var result = LayoutResult(canvasW: canvasW, canvasH: canvasH, pageW: pageW, pageH: pageH,
                                  landscape: landscape, bleed: bleed, margin: sheet.margin,
                                  rect: rect,
                                  // The cut: around the white border with crop marks; the photo itself when the border
                                  // runs to the paper's edge.
                                  trim: fromEdge ? (clip ?? rect) : (clip ?? rect).insetBy(dx: CGFloat(-b), dy: CGFloat(-b)),
                                  otherCell: other, cropMarks: marks, markScale: sheet.markScale,
                                  halfMaxLong: halfMaxLong, clip: clip)

        // Custom reaching into the driver's margin: the printer can't put ink there, so the print goes borderless
        // when this sheet and feed allow it (no rear slot, which is the only feed with extra bottom room).
        // Otherwise it stays as it is, and overflow tells the controls to warn.
        if mode == .custom {
            let printableArea = printable(sheet.margin).insetBy(dx: -0.5, dy: -0.5)
            if !printableArea.contains(result.printed) {
                if sheet.borderless && extra == 0 {
                    // The borderless canvas can be larger than the paper (P900): move everything by the difference.
                    let dx = landscape ? (sheet.bleedH - sheet.paperH) / 2 : (sheet.bleedW - sheet.paperW) / 2
                    let dy = landscape ? (sheet.bleedW - sheet.paperW) / 2 : (sheet.bleedH - sheet.paperH) / 2
                    func shift(_ r: CGRect) -> CGRect { r.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy)) }
                    result.canvasW = sheet.bleedW
                    result.canvasH = sheet.bleedH
                    result.pageW = landscape ? sheet.bleedH : sheet.bleedW
                    result.pageH = landscape ? sheet.bleedW : sheet.bleedH
                    result.bleed = true
                    result.cropMarks = false
                    result.rect = shift(result.rect)
                    result.trim = shift(result.trim)
                    result.clip = result.clip.map(shift)
                    result.autoBorderless = true
                } else {
                    result.overflow = true
                }
            }
        }
        return result
    }

    /// Puts a w x h box inside avail using the alignment. If the box is bigger than the space, it is centered.
    private static func place(_ w: Double, _ h: Double, in avail: CGRect,
                              hAlign: HAlign, vAlign: VAlign) -> CGRect {
        let slackX = Double(avail.width) - w
        let slackY = Double(avail.height) - h
        let x = slackX >= 0 ? Double(avail.minX) + slackX * hAlign.factor : Double(avail.minX) + slackX / 2
        let y = slackY >= 0 ? Double(avail.minY) + slackY * vAlign.factor : Double(avail.minY) + slackY / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - Papers

struct PaperPreset: Identifiable, Hashable {
    let id: String          // profile file name
    var name: String
    var url: URL
    var mediaCode: String
    var hidden: Bool
    /// Zine mode keeps its own list: a paper can be shown for zines and hidden for prints, or the other way.
    var hiddenInZine: Bool = false
}

struct PaperOverride: Codable {
    var mediaCode: String?
    var hidden: Bool?
    var hiddenInZine: Bool?  // zine mode's list; until set, it follows `hidden`
    var frontFeed: Bool?     // feed through the front "Thick" path instead of the top sheet feeder
    var overcoat: Bool?      // Black Enhance Overcoat
    var glossSmooth: Bool?   // Gloss Smoothing
    var bottomEdge: Bool?    // Bottom Edge Print Quality Priority
    var highSpeed: Bool?     // bidirectional printing (driver default in this app: on)
    var feed: String?        // ET-8550: PaperFeed raw value, where this paper is usually loaded
    var thickPaper: Bool?    // ET-8550: "Thick paper and envelopes", raises the head to avoid scuffs
}

enum PaperCatalog {
    static func displayName(for file: String) -> String {
        let base = (file as NSString).deletingPathExtension
        let known: [String: String] = [
            "cifa_p900_baryta2_310_p_bk": "Canson Baryta II",
            "cifa_p900_ragphot310_m_bk": "Canson Rag Photographique",
            "Hannemuele_PhotoRag": "Hahnemühle Photo Rag",
        ]
        if let k = known[base] { return k }
        let epsonPrefix = "Epson_SC-P900_700_"
        if base.hasPrefix(epsonPrefix) {
            return "Epson " + splitCamel(String(base.dropFirst(epsonPrefix.count)))
        }
        // Epson's ET-8550 profiles, installed with the driver: "EPSON ET-8550 L8180 Series Premium Glossy"
        let etPrefix = "EPSON ET-8550 L8180 Series "
        if base.hasPrefix(etPrefix) {
            let rest = String(base.dropFirst(etPrefix.count))
            return rest == "Standard" ? "Plain paper (Epson)" : "Epson " + rest
        }
        if base.hasPrefix("RR ") {
            let rest = String(base.dropFirst(3)).replacingOccurrences(of: " EpP900", with: "")
            return "Red River " + rest
        }
        // Hahnemühle's own ET-8550 profiles: "HFA_EpsonET-8550_MK_PhotoRagMattBaryta"
        if let r = base.range(of: #"^HFA_Epson[^_]*_(MK|PK)_"#, options: .regularExpression) {
            return "Hahnemühle " + words(String(base[r.upperBound...]))
        }
        // Hahnemühle packs made for the ET-8500/8550: "ET85XX_HM_FA_Bamboo-Gloss-Baryta"
        if let r = base.range(of: #"^ET85XX_HM_FA_"#, options: .regularExpression) {
            return "Hahnemühle " + words(String(base[r.upperBound...]))
        }
        // Awagami washi: "KOZO THIN:THICK WHITE ET-8550 PPM" (a "/" in the file name shows as ":")
        let upper = base.uppercased()
        if upper.contains("KOZO") || upper.contains("UNRYU") {
            let name = base.replacingOccurrences(of: #"\s*ET-?8550.*$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: ":", with: "/")
                .replacingOccurrences(of: #"\s*/\s*"#, with: " / ", options: .regularExpression)
            return "Awagami " + name.lowercased().capitalized
        }
        return base.replacingOccurrences(of: "_", with: " ")
    }

    /// "PhotoRagMattBaryta" or "Bamboo-Gloss-Baryta" -> "Photo Rag Matt Baryta", "Bamboo Gloss Baryta".
    /// Papers that profile makers spell differently get Hahnemühle's own name, so they line up.
    static func words(_ s: String) -> String {
        let name = splitCamel(s.replacingOccurrences(of: "-", with: " "))
        let hahnemuhleNames = ["Agave Sisal": "Agave", "Hemp Hanf": "Hemp",
                               "Albrecht Duerer": "Albrecht Dürer", "Albrecht Durer": "Albrecht Dürer"]
        return hahnemuhleNames[name] ?? name
    }

    /// Who made a profile, to tell apart two papers that end up with the same name.
    static func source(of file: String) -> String {
        let n = file.lowercased()
        if n.hasPrefix("hfa_") { return "Hahnemühle profile" }
        if n.hasPrefix("et85xx_") { return "ET-8500/8550 pack" }
        if n.hasPrefix("epson") { return "Epson profile" }
        return (file as NSString).deletingPathExtension
    }

    /// Print history stores the paper name, so records saved under an older, longer name
    /// are renamed on load. That keeps one paper from being counted as two.
    static func currentName(_ saved: String) -> String {
        let renamed = [
            "Canson Baryta II 310 (Cifa)": "Canson Baryta II",
            "Canson Rag Photographique 310 (Cifa)": "Canson Rag Photographique",
        ]
        return renamed[saved] ?? saved
    }

    static func splitCamel(_ s: String) -> String {
        var out = ""
        for (i, ch) in s.enumerated() {
            if i > 0, ch.isUppercase, let last = out.last, last != " ", last != "-" {
                out.append(" ")
            }
            out.append(ch)
        }
        return out
    }

    /// First guess at the Epson media type for a profile, by the printer's own rules. Editable in the app.
    static func guessMedia(for file: String) -> String { Printer.profile.guessMedia(file) }

    /// SC-P900: the paper maker's published SC-P900 setting when there is one, a guess by paper type otherwise.
    static func guessP900Media(for file: String) -> String {
        if let m = makerMedia(for: file) { return m }
        let n = file.lowercased()
        if n.contains("baryta") { return "157" }
        if n.contains("luster") || n.contains("lustre") { return "27" }
        if n.contains("canvassatin") { return "153" }
        // Red River publishes Luster for its satin papers (UltraPro Satin); Arctic Polar Satin is no longer listed.
        if n.hasPrefix("rr ") && n.contains("satin") { return "27" }
        if n.contains("canvasmatte") { return "155" }
        if n.contains("washi") { return "181" }
        if n.contains("watercolor") { return "17" }
        if n.contains("velvet") { return "53" }
        if n.contains("ultrasmooth") { return "88" }
        if n.contains("proofing") { return "106" }
        if n.contains("presentationpapermatte") { return "14" }
        if n.contains("premiumphotopapersemi") { return "15" }
        if n.contains("premiumphotopaperglossy") { return "13" }
        if n.contains("photopaperglossy") { return "145" }
        if n.contains("palo duro") || n.contains("aurora") { return "183" }
        if n.contains("satin") { return "15" }
        if n.contains("gloss") { return "13" }
        if n.contains("standard") { return "13" }
        return "183"
    }

    /// The media type the paper maker publishes for the SC-P900/P700, or nil when the maker publishes none.
    /// Sources: Moab's media setting in the profile file name, Canson's ICC page, Hahnemühle's P700/P900
    /// printer-settings sheets and Red River's P700/P900 profile page (checked December 2026).
    /// Table from codyo32's Windows port (codyo32/Print-Studio-Windows, Papers.cs MediaFor).
    static func makerMedia(for file: String) -> String? {
        let glossy = "13", semigloss = "15", luster = "27", velvet = "53", baryta = "157"
        let presMatte = "14", watercolor = "17", canvasMatte = "155"
        let base = (file as NSString).deletingPathExtension

        func match(_ pattern: String, _ s: String) -> NSTextCheckingResult? {
            let re = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
        }
        func group(_ m: NSTextCheckingResult, _ name: String, _ s: String) -> String {
            guard let r = Range(m.range(withName: name), in: s) else { return "" }
            return String(s[r])
        }

        // Moab: "MOAB <Paper> <Printer> <SETTING>", the last word is Moab's media setting.
        if base.uppercased().hasPrefix("MOAB "), let m = match(#"\s(?<code>[A-Z]{2,4})$"#, base) {
            switch group(m, "code", base).uppercased() {
            case "WRW": return watercolor
            case "EM", "EEM", "UPPM": return presMatte
            case "PGP", "PPPG": return glossy
            case "EPL": return luster
            case "PPSG": return semigloss
            case "VFA": return velvet
            default: break
            }
        }

        // Canson Infinity: cifa_<printer>_<code><weight>_<p|m>_bk
        if let m = match(#"^cifa_[^_]+_(?<code>[a-z]+?)(?<v>2)?_?\d{3}"#, base) {
            switch group(m, "code", base).lowercased() + group(m, "v", base) {
            case "aqua", "edition", "ragphot", "ragphotd", "pmk", "velin": return velvet
            case "baryta2", "lustre", "satin", "platine": return luster
            case "gloss", "hgloss": return glossy
            case "phdcanvas": return canvasMatte
            default: break
            }
        }

        // Hahnemühle: on the P900 every matte (MK) paper is Velvet Fine Art, every glossy (PK) paper Baryta.
        // Monet and Leonardo are not on Hahnemühle's sheet.
        if match("^HFA", base) != nil, match("Monet|Leonardo", base) == nil {
            if match("_PK_", base) != nil { return baryta }
            if match("_MK_", base) != nil { return velvet }
        }

        // Hahnemühle profiles renamed by hand ("Hannemuele_PhotoRag"): same rule, glossy papers by name.
        if match("hahnem|hannem|hahnemuehle", base) != nil, match("^HFA", base) == nil {
            if match("baryta|pearl|satin|gloss|lustre|luster|metallic", base) != nil { return baryta }
            return velvet
        }

        // Red River: "RR <Paper> Ep<printer> [MK|PK]", with abbreviations spelled out before matching.
        if base.uppercased().hasPrefix("RR ") {
            var p = String(base.dropFirst(3))
            let words: [(String, String)] = [
                ("Arc Pol", "Arctic Polar"), ("PaloDuro SG", "Palo Duro SoftGloss"), ("PaloDuroSat", "Palo Duro Satin"),
                ("PolPearlMetallic", "Polar Pearl Metallic"), ("Prem Matt", "Premium Matte"),
                ("UPGloss", "UltraPro Gloss"), ("UPSatin", "UltraPro Satin"),
            ]
            for (from, to) in words { p = p.replacingOccurrences(of: from, with: to) }
            let rr = String(p.lowercased().filter { $0.isLetter || $0.isNumber })
            func has(_ k: String) -> Bool { rr.contains(k) }
            if has("polarmatte") || has("premiummatte") || has("riverlinen") || has("papercanvas") { return presMatte }
            if has("aurora") { return velvet }
            // Palo Duro Smooth Rag and Etching are matte cotton papers (matte black ink), not luster.
            if has("paloduro") && !has("softgloss") && (has("smooth") || has("etching") || has("rag")) { return velvet }
            if has("trinityriver") { return velvet }
            if has("hanji") || has("colorjet") { return presMatte }
            if has("adhesivematte") { return "2" }   // Presentation Paper Matte
            if has("arcticpolarluster") || has("bigbend") || has("paloduro") || has("polarlustermetallic")
                || has("ultraprosatin") || has("ultraproluster") || has("ultraprosemiglossduo") { return luster }
            if has("pecosgloss") || has("ultraprogloss") || has("polarglossmetallic") { return glossy }
        }
        return nil
    }

    /// ET-8550 media type by paper kind. The driver has no luster or baryta setting; Epson pairs its
    /// Premium Luster profile with Premium Semigloss, and matte cotton papers with Velvet Fine Art.
    static func guessET8550Media(for file: String) -> String {
        let n = file.lowercased()
        // Hahnemühle's ET-8500/8550 profiles (HFA_EpsonET-8550_MK_..., ET85XX_HM_FA_...): its color-check
        // charts give Velvet Fine Art for matte papers and Premium Semigloss for glossy ones.
        if n.hasPrefix("hfa_") || n.contains("_hm_fa_") || n.contains("hahnem") {
            if n.contains("_pk_") || n.contains("gloss") || n.contains("baryta") && !n.contains("matt")
                || n.contains("pearl") || n.contains("satin") || n.contains("luster") || n.contains("lustre") { return "15" }
            return "53"
        }
        // Washi (Awagami Kozo, Unryu) and etching papers are matte.
        if n.contains("washi") || n.contains("kozo") || n.contains("unryu") || n.contains("etching") { return "53" }
        if n.contains("ultra glossy") || n.contains("ultraglossy") { return "92" }
        if n.contains("premium glossy") || n.contains("premiumglossy") { return "13" }
        if n.contains("photo glossy") || n.contains("photo paper glossy") { return "145" }
        if n.contains("photo quality ink jet") { return "2" }
        if n.contains("standard") || n.contains("plain") { return "0" }
        if n.contains("luster") || n.contains("lustre") || n.contains("semigloss") || n.contains("semi-gloss")
            || n.contains("satin") || n.contains("pearl") || n.contains("baryta") { return "15" }
        if n.contains("velvet") || n.contains("rag") || n.contains("cotton") || n.contains("fine art")
            || n.contains("watercolor") { return "53" }
        if n.contains("matte") { return "12" }
        if n.contains("gloss") { return "13" }
        return "15"
    }

    static func guessHidden(for file: String) -> Bool {
        let n = file.lowercased()
        if Printer.otherPrinterHints.contains(where: { n.contains($0) }) { return true }
        return Printer.profile.hiddenWords.contains { n.contains($0) }
    }

    static func build(overrides: [String: PaperOverride]) -> [PaperPreset] {
        var presets: [PaperPreset] = []
        for url in ProfileScanner.printerProfiles() {
            let file = url.lastPathComponent
            let o = overrides[file]
            let hidden = o?.hidden ?? guessHidden(for: file)
            presets.append(PaperPreset(
                id: file,
                name: displayName(for: file),
                url: url,
                mediaCode: o?.mediaCode ?? guessMedia(for: file),
                hidden: hidden,
                hiddenInZine: o?.hiddenInZine ?? hidden
            ))
        }
        return labelDuplicates(presets)
    }

    /// Two profiles for the same paper (Hahnemühle's own and a pack's) say where each comes from,
    /// and the list is sorted by name.
    static func labelDuplicates(_ list: [PaperPreset]) -> [PaperPreset] {
        var presets = list
        let counts = Dictionary(grouping: presets, by: \.name).mapValues(\.count)
        for i in presets.indices where (counts[presets[i].name] ?? 0) > 1 {
            presets[i].name += " (\(source(of: presets[i].id)))"
        }
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return presets
    }
}

// MARK: - ICC profile discovery

enum ProfileScanner {
    static var folders: [URL] {
        [
            URL(fileURLWithPath: "/Library/ColorSync/Profiles"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/ColorSync/Profiles"),
            URL(fileURLWithPath: Printer.epsonProfileFolder),
        ]
    }

    static func printerProfiles() -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        let fm = FileManager.default
        for folder in folders {
            guard let en = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for case let url as URL in en {
                let ext = url.pathExtension.lowercased()
                guard ext == "icc" || ext == "icm" else { continue }
                let file = url.lastPathComponent
                if seen.contains(file) { continue }
                if isPrinterRGB(url) {
                    seen.insert(file)
                    result.append(url)
                }
            }
        }
        return result
    }

    /// True for output-class (printer) profiles with an RGB color space.
    static func isPrinterRGB(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 128), data.count == 128 else { return false }
        let cls = String(data: data.subdata(in: 12..<16), encoding: .ascii)
        let space = String(data: data.subdata(in: 16..<20), encoding: .ascii)
        return cls == "prtr" && space == "RGB "
    }
}
