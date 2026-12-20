import Foundation
import CoreGraphics

// MARK: - Source pages

/// A page of the zine PDF: where its finished page (trim) is and how much bleed surrounds it.
struct ZineSourcePage {
    /// Maps the page's own coordinates to upright coordinates with the trim's corner at 0,0.
    var transform: CGAffineTransform
    /// The visible page (crop box) as seen, points.
    var size: CGSize
    /// The finished page as seen, points.
    var trimSize: CGSize
    var bleed: ZineBleed

    /// Reads one page. The trim is the PDF's TrimBox when it has one; otherwise, when the page is the
    /// format plus an even margin all round (an export with bleed but no TrimBox), the centered format;
    /// otherwise the whole page.
    init(_ page: CGPDFPage, format: ZineFormat) {
        let box = page.getBoxRect(.cropBox)
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let upright = Self.uprightTransform(box: box, rotation: rotation)
        let seen = box.applying(upright).standardized
        size = seen.size

        var trim = seen
        let trimBox = page.getBoxRect(.trimBox)
        let tolerance: CGFloat = 0.5
        let declared = trimBox.applying(upright).standardized.intersection(seen)
        if !declared.isNull, declared.width > 1, declared.height > 1,
           abs(declared.width - seen.width) > tolerance || abs(declared.height - seen.height) > tolerance {
            trim = declared
        } else {
            // The format, or a larger A size scaled down to it, inside an even bleed of up to 10 mm.
            let mm = CGFloat(Millimeters.toPoints(0.5)), most = CGFloat(Millimeters.toPoints(10))
            for want in format.knownTrimSizes {
                let bx = (seen.width - want.width) / 2
                let by = (seen.height - want.height) / 2
                if bx > mm, by > mm, bx <= most, abs(bx - by) <= mm {
                    trim = CGRect(x: seen.minX + bx, y: seen.minY + by, width: want.width, height: want.height)
                    break
                }
            }
        }
        trimSize = trim.size
        // Bleed reaches to the BleedBox when the PDF has one around the trim, so printer marks outside it
        // (an export with crop marks) are never treated as bleed. Otherwise to the edge of the page.
        var outer = seen
        let bleedBox = page.getBoxRect(.bleedBox).applying(upright).standardized.intersection(seen)
        if !bleedBox.isNull, bleedBox.contains(trim.insetBy(dx: 0.5, dy: 0.5)),
           abs(bleedBox.width - seen.width) > tolerance || abs(bleedBox.height - seen.height) > tolerance {
            outer = bleedBox
        }
        bleed = ZineBleed(left: Double(max(trim.minX - outer.minX, 0)), right: Double(max(outer.maxX - trim.maxX, 0)),
                          top: Double(max(outer.maxY - trim.maxY, 0)), bottom: Double(max(trim.minY - outer.minY, 0)))
        transform = upright.concatenating(CGAffineTransform(translationX: -trim.minX, y: -trim.minY))
    }

    /// The scale that brings the trim to `page`.
    func fit(to page: CGSize) -> Double {
        min(Double(page.width) / max(Double(trimSize.width), 1), Double(page.height) / max(Double(trimSize.height), 1))
    }

    /// Page space to the page as seen, with the crop box's corner at 0,0. Same turns as PDFPages.draw.
    static func uprightTransform(box b: CGRect, rotation: Int) -> CGAffineTransform {
        let toOrigin = CGAffineTransform(translationX: -b.minX, y: -b.minY)
        let turn: CGAffineTransform
        switch rotation {
        case 90: turn = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: b.width)
        case 180: turn = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: b.width, ty: b.height)
        case 270: turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: b.height, ty: 0)
        default: turn = .identity
        }
        return toOrigin.concatenating(turn)
    }
}

// MARK: - Imposed PDF

/// Everything the imposed PDF depends on.
struct ZineJob {
    var format: ZineFormat
    var geometry: ZineSheetGeometry
    /// Page of the padded zine → page of the PDF, or nil for a blank page.
    var padding: [Int?]
    /// Sheets per signature, for a zine sewn in signatures.
    var sheetsPerSignature = 4
    /// Creep compensation at the centre sheet of each signature, points.
    var creep: Double = 0

    /// The zine's own sheets, folded and nested.
    var sheets: [ZineSheet] {
        ZineImposition.sheets(pageCount: padding.count, format: format, sheetsPerSignature: sheetsPerSignature)
    }

    /// The printed sheets: the zine sheet on each half.
    var printSheets: [[ZineSheet?]] { ZineImposition.printSheets(sheets, format: format) }

    /// The PDF page drawn in a slot, or nil when the slot is blank.
    func sourcePage(_ position: Int) -> Int? {
        guard position >= 1, position <= padding.count else { return nil }
        return padding[position - 1]
    }
}

enum ZineBuilder {
    /// Writes the imposed PDF: page 2k-1 is the front of sheet k, page 2k its back. Source pages are
    /// drawn as vectors, clipped to their half; nothing is rasterized here.
    @discardableResult
    static func build(source: CGPDFDocument, job: ZineJob, to url: URL) throws -> Int {
        let area = job.geometry.area
        var media = CGRect(x: 0, y: 0, width: area.width, height: area.height)
        guard let ctx = CGContext(url as CFURL, mediaBox: &media, nil) else {
            throw PipelineError.failed("Could not create the imposed PDF.")
        }
        let sheets = job.printSheets
        for halves in sheets {
            for back in [false, true] {
                ctx.beginPDFPage(nil)
                for (copy, half) in halves.enumerated() {
                    guard let sheet = half else { continue }
                    let side = back ? sheet.back : sheet.front
                    for slot in ZineSlot.allCases {
                        let position = slot == .left ? side.left : side.right
                        guard let n = job.sourcePage(position), let page = source.page(at: n) else { continue }
                        let src = ZineSourcePage(page, format: job.format)
                        // A page off the format size (a little, or an A5 page printed at A6) is scaled to the
                        // trim, the same in both directions. Its bleed shrinks with it.
                        let fit = src.fit(to: job.geometry.page)
                        let place = job.geometry.placement(slot, back: back, bleed: src.bleed.scaled(fit), copy: copy,
                                                           creep: sheet.creepShift(total: job.creep))
                        ctx.saveGState()
                        ctx.clip(to: place.clip)
                        ctx.concatenate(src.transform
                            .concatenating(CGAffineTransform(scaleX: CGFloat(fit), y: CGFloat(fit)))
                            .concatenating(place.transform))
                        ctx.drawPDFPage(page)
                        ctx.restoreGState()
                    }
                }
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return sheets.count
    }
}
