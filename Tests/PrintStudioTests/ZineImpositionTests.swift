import XCTest
import CoreGraphics
@testable import P900Print

/// Writes a PDF with `count` pages of `sizeMM`, made in the test so no binary fixture is committed.
/// `trimBleedMM` adds a TrimBox that far inside the page, the way Affinity exports bleed.
func makeZinePDF(pages count: Int, sizeMM: CGSize, trimBleedMM: Double? = nil,
                 sizes: [Int: CGSize] = [:]) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("zine-test-\(UUID().uuidString.prefix(8)).pdf")
    var box = CGRect(x: 0, y: 0, width: 100, height: 100)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw PipelineError.failed("no context") }
    for i in 1...max(count, 1) where count > 0 {
        let mm = sizes[i] ?? sizeMM
        var media = CGRect(x: 0, y: 0, width: Millimeters.toPoints(Double(mm.width)),
                           height: Millimeters.toPoints(Double(mm.height)))
        var info: [String: Any] = [kCGPDFContextMediaBox as String: NSData(bytes: &media, length: MemoryLayout<CGRect>.size)]
        if let b = trimBleedMM {
            var trim = media.insetBy(dx: CGFloat(Millimeters.toPoints(b)), dy: CGFloat(Millimeters.toPoints(b)))
            info[kCGPDFContextTrimBox as String] = NSData(bytes: &trim, length: MemoryLayout<CGRect>.size)
        }
        ctx.beginPDFPage(info as CFDictionary)
        ctx.setFillColor(CGColor(gray: CGFloat(i % 10) / 10, alpha: 1))
        ctx.fill(media)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

final class ZineImpositionTests: XCTestCase {
    private func order(_ n: Int) -> [[Int]] {
        ZineImposition.saddleStitch(pageCount: n).map { [$0.front.left, $0.front.right, $0.back.left, $0.back.right] }
    }

    func testFourPages() {
        XCTAssertEqual(order(4), [[4, 1, 2, 3]])
    }

    func testEightPagesMatchTheBrief() {
        XCTAssertEqual(order(8), [[8, 1, 2, 7], [6, 3, 4, 5]])
    }

    func testTwelvePages() {
        XCTAssertEqual(order(12), [[12, 1, 2, 11], [10, 3, 4, 9], [8, 5, 6, 7]])
    }

    func testTwentyFourAndFortyFourPages() {
        for n in [24, 44] {
            let sheets = ZineImposition.saddleStitch(pageCount: n)
            XCTAssertEqual(sheets.count, n / 4)
            // Every page once.
            let all = sheets.flatMap { [$0.front.left, $0.front.right, $0.back.left, $0.back.right] }
            XCTAssertEqual(all.sorted(), Array(1...n))
            // Facing pages on each side add up to N + 1, and the back of page p is p + 1.
            for s in sheets {
                XCTAssertEqual(s.front.left + s.front.right, n + 1)
                XCTAssertEqual(s.back.left + s.back.right, n + 1)
                XCTAssertEqual(s.back.left, s.front.right + 1)
            }
            // The middle sheet carries the centre spread.
            XCTAssertEqual(sheets.last!.back, ZineSide(left: n / 2, right: n / 2 + 1))
        }
        XCTAssertEqual(order(44).first, [44, 1, 2, 43])
        XCTAssertEqual(order(44).last, [24, 21, 22, 23])
    }

    func testNotAMultipleOfFourGivesNoSheets() {
        XCTAssertTrue(ZineImposition.saddleStitch(pageCount: 22).isEmpty)
        XCTAssertTrue(ZineImposition.saddleStitch(pageCount: 0).isEmpty)
    }

    func testPaddingTwentyTwoPages() {
        let p = ZineImposition.padding(sourcePages: 22)
        XCTAssertEqual(p.count, 24)
        XCTAssertEqual(Array(p.prefix(21)), (1...21).map { Optional($0) })
        XCTAssertNil(p[21])
        XCTAssertNil(p[22])
        XCTAssertEqual(p[23], 22, "the back cover stays last")
        XCTAssertEqual(ZineImposition.blankPositions(sourcePages: 22), [22, 23])
        XCTAssertEqual(ZineValidation.blankDescription(sourcePages: 22, format: .a5Saddle),
                       "2 blank pages before the back cover: pages 22–23 are blank, page 22 moves to 24.")
    }

    func testPaddingFortyTwoPages() {
        let p = ZineImposition.padding(sourcePages: 42)
        XCTAssertEqual(p.count, 44)
        XCTAssertEqual(ZineImposition.blankPositions(sourcePages: 42), [42, 43])
        XCTAssertEqual(p.last, 42)
        XCTAssertEqual(p.compactMap { $0 }, Array(1...42))
    }

    func testNoPaddingForWholeSheets() {
        XCTAssertEqual(ZineImposition.padding(sourcePages: 44).compactMap { $0 }, Array(1...44))
        XCTAssertTrue(ZineImposition.blankPositions(sourcePages: 44).isEmpty)
    }

    // MARK: geometry

    private let a4 = CGSize(width: 595.2, height: 841.8)

    private func geometry(borderless: Bool = true, backTurned: Bool = false, bottomMargin: Double = 0) -> ZineSheetGeometry {
        ZineSheetGeometry.make(format: .a5Saddle, paper: a4, margin: 8.4, extra: 0, bottomMargin: bottomMargin,
                               borderless: borderless, backTurned: backTurned)
    }

    private func assertClose(_ a: CGFloat, _ b: CGFloat, _ msg: String = "", line: UInt = #line) {
        XCTAssertEqual(Double(a), Double(b), accuracy: 0.01, msg, line: line)
    }

    func testPagesMeetAtTheFold() {
        let g = geometry()
        let left = g.placement(.left, back: false, bleed: .none)
        let right = g.placement(.right, back: false, bleed: .none)
        assertClose(left.trim.maxY, a4.height / 2)
        assertClose(right.trim.minY, a4.height / 2)
        // Each A5 page runs across the full width of the sheet, turned.
        assertClose(left.trim.width, CGFloat(ZineFormat.a5Saddle.pageSize.height))
        assertClose(left.trim.height, CGFloat(ZineFormat.a5Saddle.pageSize.width))
        assertClose(left.trim.midX, a4.width / 2)
    }

    func testFrontPageTopsPointLeft() {
        let g = geometry()
        let p = g.placement(.left, back: false, bleed: .none)
        // The page's top edge (y = height) lands on the sheet's left side.
        let top = CGPoint(x: g.page.width / 2, y: g.page.height).applying(p.transform)
        let bottom = CGPoint(x: g.page.width / 2, y: 0).applying(p.transform)
        XCTAssertLessThan(top.x, bottom.x)
    }

    func testBackSideOrientation() {
        let same = geometry(backTurned: false)
        let turned = geometry(backTurned: true)
        // Same way: the back looks like the front, left page in the bottom half.
        XCTAssertLessThan(same.placement(.left, back: true, bleed: .none).trim.midY, a4.height / 2)
        // Turned 180°: the halves swap and the tops point right.
        let t = turned.placement(.left, back: true, bleed: .none)
        XCTAssertGreaterThan(t.trim.midY, a4.height / 2)
        let top = CGPoint(x: turned.page.width / 2, y: turned.page.height).applying(t.transform)
        let bottom = CGPoint(x: turned.page.width / 2, y: 0).applying(t.transform)
        XCTAssertGreaterThan(top.x, bottom.x)
        // The front is never turned.
        XCTAssertEqual(turned.placement(.left, back: false, bleed: .none), same.placement(.left, back: false, bleed: .none))
    }

    func testBleedOnOuterEdgesOnly() {
        let g = geometry()
        let b = Millimeters.toPoints(3)
        let left = g.placement(.left, back: false, bleed: .uniform(b))
        // Fold edge: the clip stops exactly at the trim.
        assertClose(left.clip.maxY, left.trim.maxY)
        // Outer edge (the sheet's bottom) and the page's top and bottom: bleed runs off the paper,
        // clipped to the sheet.
        assertClose(left.clip.minY, 0)
        assertClose(left.clip.minX, 0)
        assertClose(left.clip.maxX, a4.width)
        XCTAssertLessThan(left.clip.minY, left.trim.minY)

        let right = g.placement(.right, back: false, bleed: .uniform(b))
        assertClose(right.clip.minY, right.trim.minY)
        assertClose(right.clip.maxY, a4.height)
    }

    func testWithoutBorderlessBleedIsIgnoredAndPagesFitTheMargins() {
        let g = geometry(borderless: false)
        let b = Millimeters.toPoints(3)
        let left = g.placement(.left, back: false, bleed: .uniform(b))
        let right = g.placement(.right, back: false, bleed: .uniform(b))
        XCTAssertEqual(left.clip, left.trim)
        XCTAssertLessThan(g.scale, 1)
        // Inside the printable area (imposed page coordinates start at the margin corner).
        let page = CGRect(origin: .zero, size: g.area.size).insetBy(dx: -0.01, dy: -0.01)
        XCTAssertTrue(page.contains(left.trim))
        XCTAssertTrue(page.contains(right.trim))
        // Still folding at the middle of the paper.
        assertClose(left.trim.maxY + g.area.minY, a4.height / 2)
    }

    func testRearSlotKeepsTheFoldInTheMiddle() {
        let g = geometry(borderless: false, bottomMargin: Printer.rearSlotBottomMargin)
        let left = g.placement(.left, back: false, bleed: .none)
        XCTAssertGreaterThanOrEqual(left.trim.minY + g.area.minY, CGFloat(Printer.rearSlotBottomMargin) - 0.01)
        assertClose(left.trim.maxY + g.area.minY, a4.height / 2)
    }

    // MARK: imposed PDF

    func testImposedPDFHasTwoPagesPerSheet() throws {
        let src = try makeZinePDF(pages: 8, sizeMM: CGSize(width: 154, height: 216), trimBleedMM: 3)
        defer { try? FileManager.default.removeItem(at: src) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("zine-imposed-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        let job = ZineJob(format: .a5Saddle, geometry: geometry(), padding: ZineImposition.padding(sourcePages: 8))
        let sheets = try ZineBuilder.build(source: CGPDFDocument(src as CFURL)!, job: job, to: out)
        XCTAssertEqual(sheets, 2)
        let doc = try XCTUnwrap(CGPDFDocument(out as CFURL))
        XCTAssertEqual(doc.numberOfPages, 4)
        let box = doc.page(at: 1)!.getBoxRect(.mediaBox)
        assertClose(box.width, a4.width)
        assertClose(box.height, a4.height)
    }

    func testSourcePageFindsTrimAndBleed() throws {
        let src = try makeZinePDF(pages: 1, sizeMM: CGSize(width: 154, height: 216), trimBleedMM: 3)
        defer { try? FileManager.default.removeItem(at: src) }
        let page = CGPDFDocument(src as CFURL)!.page(at: 1)!
        let s = ZineSourcePage(page, format: .a5Saddle)
        XCTAssertEqual(Millimeters.fromPoints(Double(s.trimSize.width)), 148, accuracy: 0.1)
        XCTAssertEqual(Millimeters.fromPoints(s.bleed.left), 3, accuracy: 0.1)
        XCTAssertEqual(Millimeters.fromPoints(s.bleed.top), 3, accuracy: 0.1)
    }

    func testSourcePageWithBleedButNoTrimBox() throws {
        let src = try makeZinePDF(pages: 1, sizeMM: CGSize(width: 154, height: 216))
        defer { try? FileManager.default.removeItem(at: src) }
        let s = ZineSourcePage(CGPDFDocument(src as CFURL)!.page(at: 1)!, format: .a5Saddle)
        XCTAssertEqual(Millimeters.fromPoints(Double(s.trimSize.height)), 210, accuracy: 0.1)
        XCTAssertEqual(Millimeters.fromPoints(s.bleed.smallest), 3, accuracy: 0.1)
    }
    // MARK: v2: signatures, A6 two up, creep

    func testSignaturesAreSmallBookletsInOrder() {
        // 32 pages, 4 sheets per signature: pages 1–16 then 17–32.
        let sheets = ZineImposition.signatures(pageCount: 32, sheetsPerSignature: 4)
        XCTAssertEqual(sheets.count, 8)
        XCTAssertEqual(sheets.map(\.signature), [1, 1, 1, 1, 2, 2, 2, 2])
        XCTAssertEqual(sheets[0].front, ZineSide(left: 16, right: 1))
        XCTAssertEqual(sheets[3].back, ZineSide(left: 8, right: 9))
        XCTAssertEqual(sheets[4].front, ZineSide(left: 32, right: 17))
        XCTAssertEqual(sheets[4].back, ZineSide(left: 18, right: 31))
        XCTAssertEqual(sheets[7].back, ZineSide(left: 24, right: 25))
        let all = sheets.flatMap { [$0.front.left, $0.front.right, $0.back.left, $0.back.right] }
        XCTAssertEqual(all.sorted(), Array(1...32))
    }

    func testLastSignatureTakesTheRest() {
        XCTAssertEqual(ZineImposition.signatureSizes(sheets: 11, perSignature: 4), [4, 4, 3])
        XCTAssertEqual(ZineImposition.signatureSizes(sheets: 8, perSignature: 4), [4, 4])
        XCTAssertEqual(ZineImposition.signatureSizes(sheets: 3, perSignature: 4), [3])
        let sheets = ZineImposition.signatures(pageCount: 44, sheetsPerSignature: 4)
        XCTAssertEqual(sheets.last?.signature, 3)
        XCTAssertEqual(sheets.last?.back, ZineSide(left: 38, right: 39))
        XCTAssertEqual(ZineValidation.signatureSummary(sheets: 11, perSignature: 4), "in 3 signatures (4, 4, 3 sheets)")
        XCTAssertEqual(ZineValidation.signatureSummary(sheets: 8, perSignature: 4), "in 2 signatures (4 sheets each)")
    }

    func testOneBigSignatureIsSaddleStitch() {
        XCTAssertEqual(ZineImposition.signatures(pageCount: 44, sheetsPerSignature: 11),
                       ZineImposition.saddleStitch(pageCount: 44))
    }

    func testCreepGrowsTowardTheCentreSheet() {
        let sheets = ZineImposition.saddleStitch(pageCount: 20)
        XCTAssertEqual(sheets.first!.creepShift(total: 1), 0)
        XCTAssertEqual(sheets.last!.creepShift(total: 1), 1)
        XCTAssertEqual(sheets[2].creepShift(total: 1), 0.5)
        XCTAssertEqual(ZineImposition.saddleStitch(pageCount: 4)[0].creepShift(total: 1), 0)
    }

    func testCreepMovesPagesTowardTheFoldButKeepsTheClip() {
        let g = geometry()
        let shift = Millimeters.toPoints(1)
        let plain = g.placement(.left, back: false, bleed: .none)
        let crept = g.placement(.left, back: false, bleed: .none, creep: shift)
        XCTAssertEqual(crept.clip, plain.clip)
        XCTAssertEqual(crept.trim, plain.trim)
        // The page's outer corner moves up, toward the fold in the middle of the sheet.
        let a = CGPoint.zero.applying(plain.transform), b = CGPoint.zero.applying(crept.transform)
        assertClose(b.y - a.y, CGFloat(shift))
        let right = g.placement(.right, back: false, bleed: .none, creep: shift)
        let r0 = CGPoint.zero.applying(g.placement(.right, back: false, bleed: .none).transform)
        assertClose(CGPoint.zero.applying(right.transform).y - r0.y, -CGFloat(shift))
    }

    private func a6(borderless: Bool = true, backTurned: Bool = false) -> ZineSheetGeometry {
        ZineSheetGeometry.make(format: .a6TwoUp, paper: a4, margin: 8.4, extra: 0, bottomMargin: 0,
                               borderless: borderless, backTurned: backTurned)
    }

    func testA6TwoCopiesMeetAtTheCutAndTheFold() {
        let g = a6()
        let page = ZineFormat.a6TwoUp.pageSize
        for copy in 0..<2 {
            let l = g.placement(.left, back: false, bleed: .none, copy: copy).trim
            let r = g.placement(.right, back: false, bleed: .none, copy: copy).trim
            assertClose(l.maxX, a4.width / 2)
            assertClose(r.minX, a4.width / 2)
            assertClose(l.width, page.width)
            assertClose(l.height, page.height)
            if copy == 0 { assertClose(l.minY, a4.height / 2) } else { assertClose(l.maxY, a4.height / 2) }
        }
        // Upright: the page's top stays up.
        let p = g.placement(.left, back: false, bleed: .none, copy: 0)
        XCTAssertGreaterThan(CGPoint(x: 0, y: page.height).applying(p.transform).y, CGPoint.zero.applying(p.transform).y)
    }

    func testA6BleedNeverAtTheCut() {
        let g = a6()
        let b = Millimeters.toPoints(3)
        let top = g.placement(.left, back: false, bleed: .uniform(b), copy: 0)
        assertClose(top.clip.minY, top.trim.minY)
        assertClose(top.clip.maxX, top.trim.maxX)
        XCTAssertGreaterThan(top.clip.maxY, top.trim.maxY)
        assertClose(top.clip.minX, 0)   // the outer edge runs off the paper
        let bottom = g.placement(.right, back: false, bleed: .uniform(b), copy: 1)
        assertClose(bottom.clip.maxY, bottom.trim.maxY)
        assertClose(bottom.clip.minX, bottom.trim.minX)
        XCTAssertLessThan(bottom.clip.minY, bottom.trim.minY)
    }

    func testA6WithMarginsFits() {
        let g = a6(borderless: false)
        let box = CGRect(origin: .zero, size: g.area.size).insetBy(dx: -0.01, dy: -0.01)
        for copy in 0..<2 {
            for slot in ZineSlot.allCases {
                XCTAssertTrue(box.contains(g.placement(slot, back: false, bleed: .none, copy: copy).trim))
            }
        }
    }

    func testA6ImposedPDF() throws {
        let src = try makeZinePDF(pages: 8, sizeMM: CGSize(width: 111, height: 154), trimBleedMM: 3)
        defer { try? FileManager.default.removeItem(at: src) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("zine-a6-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        let job = ZineJob(format: .a6TwoUp, geometry: a6(), padding: ZineImposition.padding(sourcePages: 8, format: .a6TwoUp))
        XCTAssertEqual(try ZineBuilder.build(source: CGPDFDocument(src as CFURL)!, job: job, to: out), 2)
        XCTAssertEqual(CGPDFDocument(out as CFURL)?.numberOfPages, 4)
        let r = ZineValidation.validate(url: src, format: .a6TwoUp, borderless: true)
        XCTAssertFalse(r.hasErrors, "\(r.errors)")
        XCTAssertTrue(r.checks.first?.message.contains("2 zines per run") == true)
    }

    func testA6CutAndStackedPairsSheetsForOneZine() {
        let pairs = { (n: Int) -> [[Int?]] in
            let sheets = ZineImposition.sheets(pageCount: n, format: .a6Single)
            return ZineImposition.printSheets(sheets, format: .a6Single).map { $0.map { h in h.flatMap { sheets.firstIndex(of: $0) } } }
        }
        // 16 pages: 4 zine sheets on 2 A4; cut, top pile on bottom pile gives 0, 1, 2, 3.
        XCTAssertEqual(pairs(16), [[0, 2], [1, 3]])
        // 12 pages: 3 zine sheets, the bottom of the last A4 is empty.
        XCTAssertEqual(pairs(12), [[0, 2], [1, nil]])
        XCTAssertEqual(pairs(44).count, 6)
    }

    func testA6CutAndStackedImposedPDF() throws {
        let src = try makeZinePDF(pages: 12, sizeMM: CGSize(width: 111, height: 154), trimBleedMM: 3)
        defer { try? FileManager.default.removeItem(at: src) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("zine-a6s-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        let job = ZineJob(format: .a6Single, geometry: a6(), padding: ZineImposition.padding(sourcePages: 12, format: .a6Single))
        XCTAssertEqual(try ZineBuilder.build(source: CGPDFDocument(src as CFURL)!, job: job, to: out), 2)
        XCTAssertEqual(CGPDFDocument(out as CFURL)?.numberOfPages, 4)
        let r = ZineValidation.validate(url: src, format: .a6Single, borderless: true)
        XCTAssertFalse(r.hasErrors, "\(r.errors)")
        XCTAssertTrue(r.checks.first?.message.contains("2 sheets") == true, "\(r.checks.first?.message ?? "")")
    }

    func testBleedBoxKeepsPrinterMarksOut() throws {
        // A page with 3 mm bleed and 10 mm more for crop marks: bleed stops at the BleedBox.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zine-marks-\(UUID().uuidString.prefix(8)).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let m = CGFloat(Millimeters.toPoints(13))
        var media = CGRect(x: 0, y: 0, width: ZineFormat.a5Saddle.pageSize.width + 2 * m,
                           height: ZineFormat.a5Saddle.pageSize.height + 2 * m)
        var trim = media.insetBy(dx: m, dy: m)
        var bleed = trim.insetBy(dx: -CGFloat(Millimeters.toPoints(3)), dy: -CGFloat(Millimeters.toPoints(3)))
        let info: [String: Any] = [
            kCGPDFContextMediaBox as String: NSData(bytes: &media, length: MemoryLayout<CGRect>.size),
            kCGPDFContextTrimBox as String: NSData(bytes: &trim, length: MemoryLayout<CGRect>.size),
            kCGPDFContextBleedBox as String: NSData(bytes: &bleed, length: MemoryLayout<CGRect>.size),
        ]
        ctx.beginPDFPage(info as CFDictionary)
        ctx.endPDFPage()
        ctx.closePDF()
        let s = ZineSourcePage(CGPDFDocument(url as CFURL)!.page(at: 1)!, format: .a5Saddle)
        XCTAssertEqual(Millimeters.fromPoints(Double(s.trimSize.width)), 148, accuracy: 0.1)
        XCTAssertEqual(Millimeters.fromPoints(s.bleed.left), 3, accuracy: 0.1)
        XCTAssertEqual(Millimeters.fromPoints(s.bleed.top), 3, accuracy: 0.1)
    }

    func testET8550PrintsEachJobLastPageFirst() throws {
        // Zine passes go out as one job written last first for this driver, so sheet 1 still prints first.
        let et = try String(contentsOf: ppdURL(.et8550), encoding: .isoLatin1)
        XCTAssertTrue(Printer.ppdPrintsLastPageFirst(et))
        XCTAssertFalse(Printer.ppdPrintsLastPageFirst("*DefaultOutputOrder: Normal\n"))
        XCTAssertFalse(Printer.ppdPrintsLastPageFirst("*PPD-Adobe: \"4.3\"\n"))
    }

    func testZineNeverPrintsInBlackAndWhite() throws {
        // Photo mode's black and white sent color zine pages through Black and White Photo (EPIJ_Ink_=3).
        let app = AppState.shared
        let was = app.blackAndWhite
        defer { app.blackAndWhite = was }
        app.blackAndWhite = true
        XCTAssertNotNil(app.driverSettings.blackAndWhite, "photo mode is in black and white")
        let d = ZineState.shared.driverSettings
        XCTAssertNil(d.blackAndWhite)
        let sheet = try XCTUnwrap(SheetSize.all.first { $0.id == "a4" })
        let options = Dictionary(Printer.driverOptions(sheet: sheet, bleed: true, mediaCode: "2", driver: d),
                                 uniquingKeysWith: { $1 })
        if let ink = options["EPIJ_Ink_"] { XCTAssertEqual(ink, "1") }
        XCTAssertNil(options["EPIJ_MoGm"])
    }

    func testZineBlackAndWhiteOnlyWhenEveryPageIs() {
        let z = ZineState.shared
        defer { z.blackAndWhite = false; z.colorPages = nil }
        z.blackAndWhite = true
        z.colorPages = nil              // still checking
        XCTAssertNil(z.driverSettings.blackAndWhite)
        z.colorPages = [3, 7]           // some pages in color
        XCTAssertNil(z.driverSettings.blackAndWhite)
        z.colorPages = []               // all black and white
        XCTAssertNotNil(z.driverSettings.blackAndWhite)
        XCTAssertEqual(z.driverSettings.inkCode, "3")
    }
}
