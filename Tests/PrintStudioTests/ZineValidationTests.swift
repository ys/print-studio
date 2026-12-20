import XCTest
import CoreGraphics
@testable import P900Print

final class ZineValidationTests: XCTestCase {
    private let a5 = CGSize(width: 148, height: 210)
    private let a5Bleed = CGSize(width: 154, height: 216)

    private func check(_ url: URL, borderless: Bool = true, addBlanks: Bool = false) -> ZineReport {
        defer { try? FileManager.default.removeItem(at: url) }
        return ZineValidation.validate(url: url, format: .a5Saddle, borderless: borderless, addBlanks: addBlanks)
    }

    func testGoodFilePassesWithBleed() throws {
        let r = check(try makeZinePDF(pages: 8, sizeMM: a5Bleed, trimBleedMM: 3))
        XCTAssertFalse(r.hasErrors, "\(r.errors)")
        XCTAssertFalse(r.has(.noBleed))
        XCTAssertEqual(r.bleedMM, 3, accuracy: 0.1)
        XCTAssertTrue(r.has(.summary, .ok))
    }

    func testWrongSize() throws {
        let r = check(try makeZinePDF(pages: 4, sizeMM: CGSize(width: 105, height: 148)))
        XCTAssertTrue(r.has(.wrongSize, .error))
    }

    func testAnA4FileIsScaledButLooksImposed() throws {
        let r = check(try makeZinePDF(pages: 4, sizeMM: CGSize(width: 210, height: 297)))
        XCTAssertFalse(r.has(.wrongSize))
        XCTAssertEqual(r.scale, 148.0 / 210, accuracy: 0.01)
        XCTAssertTrue(r.has(.imposed, .warning))
    }

    private func checkA6(_ url: URL) -> ZineReport {
        defer { try? FileManager.default.removeItem(at: url) }
        return ZineValidation.validate(url: url, format: .a6TwoUp, borderless: true, addBlanks: false)
    }

    func testA5PagesAreScaledToA6() throws {
        let r = checkA6(try makeZinePDF(pages: 8, sizeMM: a5))
        XCTAssertFalse(r.hasErrors, "\(r.errors)")
        XCTAssertEqual(r.scale, 105.0 / 148, accuracy: 0.01)
        XCTAssertTrue(r.has(.noBleed, .warning))
    }

    func testA5BleedShrinksWithThePage() throws {
        // With a TrimBox, and without one (bleed found from the even margin around the A5 proportions).
        for trimBox in [true, false] {
            let r = checkA6(try makeZinePDF(pages: 4, sizeMM: a5Bleed, trimBleedMM: trimBox ? 3 : nil))
            XCTAssertFalse(r.hasErrors, "\(r.errors)")
            XCTAssertEqual(r.bleedMM, 3 * 105.0 / 148, accuracy: 0.1)
        }
    }

    func testOtherProportionsAreNotScaled() throws {
        let r = checkA6(try makeZinePDF(pages: 4, sizeMM: CGSize(width: 200, height: 200)))
        XCTAssertTrue(r.has(.wrongSize, .error))
    }

    func testSmallerPagesAreNotScaledUp() throws {
        let r = check(try makeZinePDF(pages: 4, sizeMM: CGSize(width: 105, height: 148)))
        XCTAssertTrue(r.has(.wrongSize, .error))
    }

    func testMixedSizes() throws {
        let r = check(try makeZinePDF(pages: 4, sizeMM: a5, sizes: [3: CGSize(width: 150, height: 210)]))
        XCTAssertTrue(r.has(.mixedSizes, .error))
    }

    func testHalfAMillimetreIsAllowed() throws {
        let r = check(try makeZinePDF(pages: 4, sizeMM: CGSize(width: 148.4, height: 209.6)))
        XCTAssertFalse(r.has(.wrongSize))
    }

    func testNoBleedWarnsOnlyWhenBorderless() throws {
        XCTAssertTrue(check(try makeZinePDF(pages: 4, sizeMM: a5), borderless: true).has(.noBleed, .warning))
        XCTAssertFalse(check(try makeZinePDF(pages: 4, sizeMM: a5), borderless: false).has(.noBleed))
    }

    func testCountNotAMultipleOfFour() throws {
        let r = check(try makeZinePDF(pages: 22, sizeMM: a5))
        XCTAssertTrue(r.has(.pageCount, .error))
        XCTAssertEqual(r.blanksNeeded, 2)
        // With blank pages added it no longer blocks printing.
        let padded = check(try makeZinePDF(pages: 22, sizeMM: a5), addBlanks: true)
        XCTAssertTrue(padded.has(.pageCount, .warning))
        XCTAssertFalse(padded.hasErrors)
    }

    func testQuartzProducerWarns() throws {
        // CGPDFContext writes "macOS … Quartz PDFContext" as the producer, like printing to PDF.
        let r = check(try makeZinePDF(pages: 4, sizeMM: a5))
        XCTAssertTrue(r.has(.producer, .warning))
        XCTAssertFalse(r.hasErrors)
    }

    func testUnreadableFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-pdf-\(UUID().uuidString.prefix(6)).pdf")
        try Data("hello".utf8).write(to: url)
        XCTAssertTrue(check(url).has(.open, .error))
    }

    func testLowResolutionImage() throws {
        // A 100 px image drawn 1 inch wide: 100 ppi.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zine-lowres-\(UUID().uuidString.prefix(6)).pdf")
        var media = CGRect(x: 0, y: 0, width: Millimeters.toPoints(148), height: Millimeters.toPoints(210))
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        let bmp = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bmp.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        bmp.fill(CGRect(x: 0, y: 0, width: 50, height: 100))
        let img = try XCTUnwrap(bmp.makeImage())
        for _ in 0..<4 {
            ctx.beginPDFPage(nil)
            ctx.draw(img, in: CGRect(x: 100, y: 100, width: 72, height: 72))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let r = check(url)
        XCTAssertTrue(r.has(.lowResolution, .warning), "\(r.checks) \(r.notes)")
    }
}
