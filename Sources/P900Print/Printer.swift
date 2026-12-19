import Foundation

// MARK: - Build configuration

/// The printers this app knows how to drive. One is chosen when the app is built (build.sh --printer).
enum PrinterModel: String, CaseIterable {
    case p900, et8550
}

/// Settings baked into Info.plist by build.sh, so one source tree builds an app per printer.
/// Without them (an older Info.plist, or `swift run`) the app is the original P900 build.
enum AppConfig {
    private static let info = Bundle.main.infoDictionary ?? [:]
    private static func string(_ key: String) -> String? {
        (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// PRINT_STUDIO_PRINTER overrides the built-in choice, for trying the other printer without a rebuild.
    static let printer: PrinterModel = {
        let raw = ProcessInfo.processInfo.environment["PRINT_STUDIO_PRINTER"] ?? string("PrintStudioPrinter")
        return raw.flatMap { PrinterModel(rawValue: $0.lowercased()) } ?? .p900
    }()
    static let appName = string("CFBundleName") ?? "Kalina Print Studio"
    /// Folder name under Application Support (settings data, inbox) and the temporary folder.
    static let dataFolder = string("PrintStudioDataFolder") ?? "P900Print"
    /// Folder name under Pictures for the print history copies.
    static let historyFolder = string("PrintStudioHistoryFolder") ?? "P900 Print History"
    /// Zine mode (build.sh --zine). PRINT_STUDIO_ZINE=1 turns it on without a rebuild, 0 turns it off.
    static let zine: Bool = {
        if let env = ProcessInfo.processInfo.environment["PRINT_STUDIO_ZINE"] {
            return ["1", "true", "yes"].contains(env.lowercased())
        }
        return info["PrintStudioZine"] as? Bool ?? false
    }()
}

// MARK: - Driver constants (taken from each printer's installed Epson PPD)

struct MediaType: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
}

/// The two print quality choices, as one printer's driver names and codes them.
struct QualityChoice {
    let label: String
    let code: String        // EPIJ_Qual
    let note: String
}

/// An ink cartridge, in the order the printer reports them over IPP (marker-names).
struct InkChannel {
    let name: String
    let rgb: (Double, Double, Double)       // swatch on paper
    let display: (Double, Double, Double)   // brighter swatch for the dark UI
}

/// Everything that differs between printers, in one place. Adding a printer is adding one of these
/// (and its case in PrinterModel), with the values from its installed Epson PPD.
struct PrinterProfile {
    /// Short model name used in messages: "P900", "ET-8550".
    let model: String
    /// Full name for headings.
    let fullName: String
    let defaultQueue: String
    /// Text that identifies this printer's CUPS queue when the saved name is gone.
    let queueMatch: String
    /// EPIJ_Medi codes from the printer's PPD.
    let mediaTypes: [MediaType]
    /// Sheet sizes the driver can print. Which of them show in the app is a setting (Settings > Sheet Sizes).
    let sheets: [SheetSize]
    /// How much bigger than the paper a borderless page is drawn, on every side, points.
    let borderlessExtra: Double
    /// Paper feeds to choose from. Empty when the printer has one sheet path and nothing to pick.
    let feeds: [PaperFeed]
    /// Per-paper switches shown under Extras, and the note under them.
    let extras: [PaperExtra]
    let extrasNote: String
    let maxQuality: QualityChoice
    let highQuality: QualityChoice
    /// Where Epson's own profiles for this printer are installed with the driver.
    let epsonProfileFolder: String
    /// The paper picked when nothing else has been chosen yet.
    let defaultProfile: String
    /// Words in a profile file name that mark it as made for another printer, so it starts hidden.
    let otherPrinterHints: [String]
    /// Words in a profile file name for papers that start hidden on this printer (canvas, plain paper).
    let hiddenWords: [String]
    /// First guess at the media type for a profile file.
    let guessMedia: (_ file: String) -> String
    /// Whether to refuse queues that don't use Epson's driver. An AirPrint queue for the same printer
    /// ignores the media, quality and color options.
    let requiresEpsonDriver: Bool
    let inks: [InkChannel]
    /// Media codes printed with Matte Black; the rest use Photo Black.
    let matteCodes: Set<String>
    /// Whether going between the two blacks costs ink (the printer swaps them), so the stats count it.
    let tracksBlackSwitches: Bool
    /// The lp options for a job: page size, paper path, media, quality, with the driver's color management off.
    let driverOptions: (_ sheet: SheetSize, _ bleed: Bool, _ mediaCode: String, _ driver: DriverSettings) -> [(String, String)]
}

extension PrinterProfile {
    static let p900 = PrinterProfile(
        model: "P900",
        fullName: "EPSON SC-P900",
        defaultQueue: "EPSON_SC_P900_Series",
        queueMatch: "p900",
        mediaTypes: [
            MediaType(code: "183", name: "Fine Art Matte"),
            MediaType(code: "27", name: "Ultra Premium Photo Paper Luster"),
            MediaType(code: "157", name: "Baryta"),
            MediaType(code: "13", name: "Premium Photo Paper Glossy"),
            MediaType(code: "15", name: "Premium Photo Paper Semigloss"),
            MediaType(code: "145", name: "Photo Paper Glossy"),
            MediaType(code: "53", name: "Velvet Fine Art Paper"),
            MediaType(code: "88", name: "UltraSmooth Fine Art Paper"),
            MediaType(code: "17", name: "Watercolor Paper Radiant White"),
            MediaType(code: "181", name: "Washi"),
            MediaType(code: "14", name: "Ultra Premium Presentation Paper Matte"),
            MediaType(code: "2", name: "Presentation Paper Matte"),
            MediaType(code: "153", name: "Canvas Satin"),
            MediaType(code: "155", name: "Canvas Matte"),
            MediaType(code: "106", name: "Proofing Paper White Semimatte"),
        ],
        sheets: [
            // The P900's original four sizes show in every region, and A4 and A3 start hidden, so its
            // Sheet picker is unchanged until they are turned on in Settings > Sheet Sizes.
            SheetSize(id: "4x6", label: "4 × 6", metricLabel: "10 × 15 cm", ppdName: "EPKG", epijSize: "74",
                      paperW: 288, paperH: 432, margin: 8.4, markScale: 0.5),
            SheetSize(id: "letter", label: "8.5 × 11", metricLabel: "Letter", ppdName: "Letter", epijSize: "4",
                      paperW: 612, paperH: 792, margin: 8.4, markScale: 0.75),
            SheetSize(id: "a4", label: "A4", ppdName: "A4", epijSize: "1",
                      paperW: 595.2, paperH: 841.8, margin: 8.4, markScale: 0.75, shownIn: .none),
            SheetSize(id: "a3", label: "A3", ppdName: "A3", epijSize: "0",
                      paperW: 841.8, paperH: 1190.6, margin: 8.4, shownIn: .none),
            SheetSize(id: "13x19", label: "13 × 19", metricLabel: "33 × 48 cm", ppdName: "EP13x19", epijSize: "10",
                      paperW: 932.6, paperH: 1369.2, margin: 8.4),
            SheetSize(id: "17x22", label: "17 × 22", metricLabel: "43 × 56 cm", ppdName: "EPUS_C", epijSize: "37",
                      paperW: 1224, paperH: 1584, margin: 8.4),
        ],
        // "Borderless, Retain Size" pages are 14 pt larger than the paper on every side.
        borderlessExtra: 14,
        feeds: [],
        extras: [.overcoat, .glossSmooth, .bottomEdge, .highSpeed],
        extrasNote: "These change how much ink goes down, so a custom profile may match a little less closely. Off by default.",
        maxQuality: QualityChoice(label: "Max Quality", code: "52", note: "5760 dpi · best for final prints"),
        highQuality: QualityChoice(label: "High Quality", code: "36", note: "1440 dpi · fast, still photo quality"),
        epsonProfileFolder: "/Library/Printers/EPSON/InkjetPrinter2/ICCProfiles/EP2010HK2.profiles/Contents/Resources",
        defaultProfile: "cifa_p900_ragphot310_m_bk.icc",
        otherPrinterHints: ["8550", "et-8"],
        hiddenWords: ["canvas", "washi", "proofing", "_standard"],
        guessMedia: PaperCatalog.guessP900Media,
        // Left off for the P900, so it behaves as it always has.
        requiresEpsonDriver: false,
        inks: [
            InkChannel(name: "Matte Black", rgb: (0.20, 0.20, 0.20), display: (0.42, 0.44, 0.47)),
            InkChannel(name: "Photo Black", rgb: (0.0, 0.0, 0.0), display: (0.13, 0.13, 0.14)),
            InkChannel(name: "Gray", rgb: (0.60, 0.60, 0.60), display: (0.60, 0.60, 0.60)),
            InkChannel(name: "Light Gray", rgb: (0.75, 0.75, 0.75), display: (0.78, 0.78, 0.78)),
            InkChannel(name: "Cyan", rgb: (0.0, 0.68, 0.94), display: (0.0, 0.68, 0.94)),
            InkChannel(name: "Vivid Magenta", rgb: (0.93, 0.0, 0.55), display: (0.93, 0.0, 0.55)),
            InkChannel(name: "Light Cyan", rgb: (0.56, 0.85, 0.97), display: (0.56, 0.85, 0.97)),
            InkChannel(name: "Vivid Light Magenta", rgb: (0.97, 0.68, 0.80), display: (0.97, 0.68, 0.80)),
            InkChannel(name: "Yellow", rgb: (1.0, 0.95, 0.0), display: (1.0, 0.95, 0.0)),
            InkChannel(name: "Violet", rgb: (0.18, 0.19, 0.57), display: (0.32, 0.34, 0.85)),
        ],
        // The P900 prints with Matte Black on matte papers and Photo Black on glossy ones, and swaps between them.
        matteCodes: ["183", "53", "88", "17", "181", "14", "2", "155"],
        tracksBlackSwitches: true,
        driverOptions: { sheet, bleed, mediaCode, driver in
            // Front - Thick is the front feed path for thick fine art paper (Epson: paper over 0.5 mm).
            let name = sheet.ppdName ?? "Letter"
            let pageSize: String
            let source: String
            if driver.frontFeed {
                pageSize = name + (bleed ? ".SheetNMgnRet" : ".SheetMax")
                source = bleed ? "41" : "31"   // 41 = Front - Thick, Borderless Retain Size; 31 = Front - Thick
            } else {
                pageSize = bleed ? name + ".4SideNMgnRet" : name
                source = bleed ? "40" : "2"    // 40 = Sheet, Borderless Retain Size; 2 = Sheet
            }
            var options: [(String, String)] = [
                ("PageSize", pageSize),
                ("EPIJ_Size", sheet.epijSize ?? ""),
                ("EPIJ_PSrc", source),
                ("EPIJ_Medi", mediaCode),
                ("EPIJ_Ink_", driver.inkCode),              // 1 = EPSON PrecisionDot, 3 = Advanced B&W Photo
                ("EPIJ_Mode", "3"),                         // Advanced
                ("EPIJ_CMat", "3"),                         // Off (No Color Management)
            ] + driver.blackAndWhiteOptions + [
                ("EPIJ_PrntMode", driver.quality.prtMode),  // Max Quality = 4, High Quality = 3
                ("EPIJ_Qual", driver.quality.qual),         // SuperPhoto 5760 dpi = 52, Photo 1440 dpi = 36
                ("EPIJ_Bi_D", driver.highSpeed ? "1" : "0"), // High Speed (bidirectional)
                ("EPIJ_FDet", "1"),                         // Finest Detail on
                ("print-scaling", "none"),
            ]
            if driver.overcoat { options.append(("EPIJ_OvCt", "1")) }      // Black Enhance Overcoat
            if driver.glossSmooth { options.append(("EPIJ_AnGl", "1")) }   // Gloss Smoothing
            if driver.bottomEdge { options.append(("EPIJ_BEQP", "1")) }    // Bottom Edge Print Quality Priority
            return options
        }
    )

    static let et8550 = PrinterProfile(
        model: "ET-8550",
        fullName: "EPSON ET-8550",
        defaultQueue: "EPSON_ET_8550_Series",
        queueMatch: "8550",
        mediaTypes: [
            // Photo papers first. The ET-8550 driver has no luster or baryta setting.
            MediaType(code: "13", name: "Epson Premium Glossy"),
            MediaType(code: "15", name: "Epson Premium Semigloss"),
            MediaType(code: "92", name: "Epson Ultra Glossy"),
            MediaType(code: "145", name: "Photo Paper Glossy"),
            MediaType(code: "53", name: "Velvet Fine Art Paper"),
            MediaType(code: "12", name: "Epson Matte"),
            MediaType(code: "2", name: "Epson Photo Quality Ink Jet"),
            MediaType(code: "159", name: "Thick paper 1 (0.8 mm)"),
            MediaType(code: "160", name: "Thick paper 2 (1.3 mm)"),
            MediaType(code: "0", name: "Plain paper"),
        ],
        sheets: [
            // Metric names are the driver's own ("10 x 15 cm (4 x 6 in)"), or the size rounded to a centimeter.
            // Which sizes show at first depends on the Mac's region; Settings > Sheet Sizes changes it.
            SheetSize(id: "4x6", label: "4 × 6", metricLabel: "10 × 15 cm", ppdName: "EPKG", epijSize: "74",
                      paperW: 288, paperH: 432, margin: 8.4, markScale: 0.5, rearSlot: false),
            SheetSize(id: "5x7", label: "5 × 7", metricLabel: "13 × 18 cm", ppdName: "EPPhotoPaper2L", epijSize: "76",
                      paperW: 360, paperH: 504.4, margin: 8.4, markScale: 0.6, rearSlot: false),
            SheetSize(id: "8x10", label: "8 × 10", metricLabel: "20 × 25 cm", ppdName: "EP8x10in", epijSize: "29",
                      paperW: 576, paperH: 720, margin: 8.4, markScale: 0.75, shownIn: .imperial),
            SheetSize(id: "letter", label: "8.5 × 11", metricLabel: "Letter", ppdName: "Letter", epijSize: "4",
                      paperW: 612, paperH: 792, margin: 8.4, markScale: 0.75, shownIn: .imperial),
            SheetSize(id: "a4", label: "A4", ppdName: "A4", epijSize: "1",
                      paperW: 595.2, paperH: 841.8, margin: 8.4, markScale: 0.75, shownIn: .metric),
            // The driver only knows these as custom sizes: no borderless version.
            SheetSize(id: "11x14", label: "11 × 14", metricLabel: "28 × 36 cm", ppdName: nil, epijSize: nil,
                      paperW: 792, paperH: 1008, margin: 8.4, borderless: false, shownIn: .imperial),
            SheetSize(id: "a3", label: "A3", ppdName: "A3", epijSize: "0",
                      paperW: 841.8, paperH: 1190.6, margin: 8.4, shownIn: .metric),
            SheetSize(id: "12x18", label: "12 × 18", metricLabel: "30 × 46 cm", ppdName: nil, epijSize: nil,
                      paperW: 864, paperH: 1296, margin: 8.4, borderless: false, shownIn: .imperial),
            // The ET-8550 driver calls this size A3+.
            SheetSize(id: "13x19", label: "13 × 19", metricLabel: "A3+", ppdName: "EP13x19", epijSize: "10",
                      paperW: 932.6, paperH: 1369.2, margin: 8.4),
        ],
        // The driver enlarges a borderless page itself (its .NMgn sizes), so the canvas is just the paper.
        borderlessExtra: 0,
        feeds: PaperFeed.allCases,
        extras: [.thickPaper, .highSpeed],
        extrasNote: "Turn on Thick paper if heavy sheets come out scuffed. Turning High speed off is slower but can look a little smoother.",
        maxQuality: QualityChoice(label: "Best Quality", code: "307", note: "Best · slowest, for final prints"),
        highQuality: QualityChoice(label: "High Quality", code: "306", note: "High · faster, still photo quality"),
        epsonProfileFolder: "/Library/Printers/EPSON/InkjetPrinter2/ICCProfiles/EP2006PM1.profiles/Contents/Resources",
        defaultProfile: "EPSON ET-8550 L8180 Series Premium Glossy.icc",
        otherPrinterHints: ["p900", "p700", "p800", "p600", "p400", "sc-p"],
        hiddenWords: ["standard", "canvas"],
        guessMedia: PaperCatalog.guessET8550Media,
        requiresEpsonDriver: true,
        inks: [
            // MB, PB, C, Y, M, GY as the printer reports them.
            InkChannel(name: "Matte Black", rgb: (0.20, 0.20, 0.20), display: (0.42, 0.44, 0.47)),
            InkChannel(name: "Photo Black", rgb: (0.0, 0.0, 0.0), display: (0.13, 0.13, 0.14)),
            InkChannel(name: "Cyan", rgb: (0.0, 0.68, 0.94), display: (0.0, 0.68, 0.94)),
            InkChannel(name: "Yellow", rgb: (1.0, 0.95, 0.0), display: (1.0, 0.95, 0.0)),
            InkChannel(name: "Magenta", rgb: (0.93, 0.0, 0.55), display: (0.93, 0.0, 0.55)),
            InkChannel(name: "Gray", rgb: (0.60, 0.60, 0.60), display: (0.70, 0.70, 0.70)),
        ],
        // Both blacks are loaded all the time: pigment Matte Black for plain paper, envelopes and documents,
        // dye Photo Black for photo papers. Nothing is swapped or purged.
        matteCodes: ["0", "142", "93", "187"],
        tracksBlackSwitches: false,
        driverOptions: { sheet, bleed, mediaCode, driver in
            let rearSlot = driver.feed == .rearSlot
            let pageSize: String
            if let name = sheet.ppdName {
                pageSize = bleed ? name + ".NMgn" : (rearSlot ? name + ".ManuFeedBM20mm" : name)
            } else {
                pageSize = "Custom.\(Int(sheet.paperW.rounded()))x\(Int(sheet.paperH.rounded()))"
            }
            // Page Setup: 2 = Standard, 3 = Borderless, 76 = Rear Paper Feed Slot
            let pageSetup = rearSlot ? "76" : (bleed ? "3" : "2")
            var options: [(String, String)] = [
                ("PageSize", pageSize),
                ("EPIJ_PSrc", pageSetup),
                ("EPIJ_FdSo", driver.feed.feedSource),
                ("EPIJ_Medi", mediaCode),
                ("EPIJ_Ink_", driver.inkCode),                     // 1 = Color, 3 = Black and White Photo
                ("EPIJ_Mode", "3"),                                // Custom (not Automatic)
                ("EPIJ_CMat", "3"),                                // Off (No Color Adjustment)
            ] + driver.blackAndWhiteOptions + [
                ("EPIJ_Qual", driver.quality.qual),                // Best Quality = 307, High Quality = 306
                ("Resolution", "720x720dpi"),                      // the PPD's 360 dpi default is too coarse for photos
                ("EPIJ_OPT_Bi_D", driver.highSpeed ? "1" : "0"),   // Bidirectional printing
                ("EPIJ_PGEx", driver.thickPaper ? "1" : "0"),      // Thick paper and envelopes
                ("print-scaling", "none"),
            ]
            if let size = sheet.epijSize { options.insert(("EPIJ_Size", size), at: 1) }
            return options
        }
    )
}

/// The printer this app was built for, and the values that don't depend on it.
enum Printer {
    /// Tests set this to check each printer; the app always uses the one it was built for.
    static var override: PrinterModel?
    static var current: PrinterModel { override ?? AppConfig.printer }

    static var profile: PrinterProfile {
        switch current {
        case .p900: return .p900
        case .et8550: return .et8550
        }
    }

    static var model: String { profile.model }
    static var fullName: String { profile.fullName }
    static var defaultQueue: String { profile.defaultQueue }
    static var queueMatch: String { profile.queueMatch }
    static var mediaTypes: [MediaType] { profile.mediaTypes }
    static var sheets: [SheetSize] { profile.sheets }
    static var borderlessExtra: Double { profile.borderlessExtra }
    static var feeds: [PaperFeed] { profile.feeds }
    static var extras: [PaperExtra] { profile.extras }
    static var extrasNote: String { profile.extrasNote }
    static var epsonProfileFolder: String { profile.epsonProfileFolder }
    static var defaultProfile: String { profile.defaultProfile }
    static var otherPrinterHints: [String] { profile.otherPrinterHints }
    static var requiresEpsonDriver: Bool { profile.requiresEpsonDriver }

    /// What Epson's driver calls its black and white photo mode on this printer.
    static var blackAndWhiteName: String {
        switch current {
        case .p900: return "Advanced B&W Photo"
        case .et8550: return "Black and White Photo"
        }
    }

    static func mediaName(_ code: String) -> String {
        mediaTypes.first(where: { $0.code == code })?.name ?? "Media \(code)"
    }

    /// The driver's smallest white edge outside borderless, for notes: ", at least 3 mm".
    static var marginNote: String { ", at least 3 mm (the printer's margin)" }

    /// Pixels per inch the image is resampled to before color conversion.
    static let targetPPI: Double = 360

    /// Rear Paper Feed Slot pages keep a 20 mm margin at the bottom (the PPD's ManuFeedBM20mm sizes).
    static let rearSlotBottomMargin: Double = 56.6

    /// True when the queue uses Epson's own driver rather than AirPrint.
    static func queueUsesEpsonDriver(_ queue: String) -> Bool {
        let ppd = "/etc/cups/ppd/\(queue).ppd"
        guard let text = try? String(contentsOfFile: ppd, encoding: .isoLatin1) else { return false }
        return text.contains("*OpenUI *EPIJ_Medi")
    }

    /// Driver options that hand color to Epson's driver in its EPSON Standard (sRGB) mode, the way a print
    /// from Preview or Affinity with the driver's defaults does. Same codes in both printers' PPDs.
    static let epsonStandardOptions: [(String, String)] = [
        ("EPIJ_CMat", "0"),      // Manual Settings
        ("EPIJ_CCor", "4"),      // EPSON Standard (sRGB)
        ("EPIJ_Gamm", "0"),      // 2.2
    ]

    /// True when the queue's driver prints each job last page first (the ET-8550's PPD says
    /// DefaultOutputOrder: Reverse, and the driver ignores outputorder=normal).
    static func queuePrintsLastPageFirst(_ queue: String) -> Bool {
        let ppd = "/etc/cups/ppd/\(queue).ppd"
        guard let text = try? String(contentsOfFile: ppd, encoding: .isoLatin1) else { return false }
        return ppdPrintsLastPageFirst(text)
    }

    static func ppdPrintsLastPageFirst(_ text: String) -> Bool {
        text.split(separator: "\n").contains { $0.hasPrefix("*DefaultOutputOrder:") && $0.contains("Reverse") }
    }

    static func driverOptions(sheet: SheetSize, bleed: Bool, mediaCode: String,
                              driver: DriverSettings) -> [(String, String)] {
        profile.driverOptions(sheet, bleed, mediaCode, driver)
    }
}

// MARK: - Sheet sizes

struct SheetSize: Identifiable {
    /// Which Macs show a size in the Sheet picker before the list is changed in Sheet > Edit.
    enum ShownIn { case all, metric, imperial, none }

    let id: String
    let label: String           // name in inches, or the ISO name (A4)
    var metricLabel: String? = nil   // name when Units is cm; nil when it's the same
    let ppdName: String?    // PageSize value in the PPD; nil for sizes the driver only knows as custom
    let epijSize: String?   // EPIJ_Size value; nil for custom sizes
    let paperW: Double      // points, portrait
    let paperH: Double
    let margin: Double      // driver margin on every side, points
    var markScale: Double = 1   // crop mark size relative to the standard marks; smaller sheets get smaller marks
    var borderless = true       // the driver has a borderless version of this size
    var rearSlot = true         // ET-8550: the driver allows the Rear Paper Feed Slot for this size
    var shownIn: ShownIn = .all

    /// Set from the Units switch (AppState.useCM), so names and sizes read in the units on screen.
    static var metric = false

    /// Whether this Mac's region uses metric, for the first list of sizes and the first Units choice.
    static var regionIsMetric: Bool { regionOverride ?? (Locale.current.measurementSystem != .us) }
    /// Tests set this to check metric and US defaults.
    static var regionOverride: Bool?

    /// The size a new print starts on: A4 on a metric Mac when the printer has it, 8.5 × 11 otherwise.
    static var startID: String {
        regionIsMetric && all.contains(where: { $0.id == "a4" && $0.shownByDefault }) ? "a4" : "letter"
    }

    /// The name to show: "10 × 15 cm" or "4 × 6", following the Units switch.
    var name: String { SheetSize.metric ? (metricLabel ?? label) : label }

    var shownByDefault: Bool {
        switch shownIn {
        case .all: return true
        case .metric: return SheetSize.regionIsMetric
        case .imperial: return !SheetSize.regionIsMetric
        case .none: return false
        }
    }

    /// Paper size for lists, in the units on screen: "210 × 297 mm" or "8.3 × 11.7 in".
    var dimensions: String {
        let metric = SheetSize.metric
        func f(_ pt: Double) -> String {
            if metric { return String(Int((pt / 72 * 25.4).rounded())) }
            let v = (pt / 72 * 10).rounded() / 10
            return v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        }
        return "\(f(paperW)) × \(f(paperH)) \(metric ? "mm" : "in")"
    }

    var bleedW: Double { paperW + 2 * Printer.borderlessExtra }
    var bleedH: Double { paperH + 2 * Printer.borderlessExtra }

    /// Every size this printer's driver can print, shown or not.
    static var all: [SheetSize] { Printer.sheets }
}

// MARK: - Paper feed

/// Where the sheet goes into the printer (ET-8550). Codes are EPIJ_FdSo values, except the rear slot,
/// which the driver selects through Page Setup (EPIJ_PSrc 76).
enum PaperFeed: String, CaseIterable, Identifiable {
    case auto, cassette1, cassette2, rearFeeder, rearSlot
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .cassette1: return "Cassette 1"
        case .cassette2: return "Cassette 2"
        case .rearFeeder: return "Rear feeder"
        case .rearSlot: return "Rear slot"
        }
    }
    var note: String {
        switch self {
        case .auto: return "The printer picks the tray loaded with this size."
        case .cassette1: return "Front photo cassette. Print side down."
        case .cassette2: return "Front main cassette. Print side down."
        case .rearFeeder: return "Rear paper feeder. Print side facing you."
        case .rearSlot: return "One thick sheet at a time (up to 1.3 mm). No borderless, 20 mm bottom margin."
        }
    }
    var feedSource: String {
        switch self {
        case .auto: return "11"
        case .cassette1: return "2"
        case .cassette2: return "3"
        case .rearFeeder, .rearSlot: return "0"
        }
    }
}

// MARK: - Per-paper switches

enum PaperExtra: String, Identifiable {
    case overcoat, glossSmooth, bottomEdge, thickPaper, highSpeed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .overcoat: return "Black Enhance Overcoat"
        case .glossSmooth: return "Gloss Smoothing"
        case .bottomEdge: return "Bottom edge quality priority"
        case .thickPaper: return "Thick paper (raises the print head)"
        case .highSpeed: return "High speed (prints both directions)"
        }
    }
    var key: WritableKeyPath<PaperOverride, Bool?> {
        switch self {
        case .overcoat: return \.overcoat
        case .glossSmooth: return \.glossSmooth
        case .bottomEdge: return \.bottomEdge
        case .thickPaper: return \.thickPaper
        case .highSpeed: return \.highSpeed
        }
    }
    /// High speed is on unless turned off; everything else is off unless turned on.
    var defaultValue: Bool { self == .highSpeed }
}

// MARK: - Job settings for the driver

enum PrintQuality: String, CaseIterable {
    case high, max
    private var choice: QualityChoice { self == .max ? Printer.profile.maxQuality : Printer.profile.highQuality }
    var label: String { choice.label }
    /// EPIJ_Qual.
    var qual: String { choice.code }
    var note: String { choice.note }
    /// P900 only: EPIJ_PrntMode.
    var prtMode: String { self == .max ? "4" : "3" }
}

/// Printer-side settings that travel with a job (everything the driver needs besides the page and media).
struct DriverSettings {
    var quality: PrintQuality = .max
    var highSpeed = true
    // P900
    var frontFeed = false
    var overcoat = false
    var glossSmooth = false
    var bottomEdge = false
    // ET-8550
    var feed: PaperFeed = .auto
    var thickPaper = false
    /// Set for Epson's black and white photo mode (P900: Advanced B&W Photo, ET-8550: Black and White Photo).
    /// The driver then makes the black and white itself, from an sRGB image, with its gray inks.
    var blackAndWhite: BlackAndWhite? = nil

    /// EPIJ_Ink_: 1 is color, 3 is the black and white photo mode. Same codes on both printers.
    var inkCode: String { blackAndWhite == nil ? "1" : "3" }

    /// The black and white mode's own settings; nothing in color.
    var blackAndWhiteOptions: [(String, String)] {
        guard let bw = blackAndWhite else { return [] }
        return [("EPIJ_ClTn", bw.toning.code),   // Color Toning
                ("EPIJ_MoGm", bw.tone.code)]     // Tone
    }

    /// Bottom margin the layout must keep clear for this feed, points.
    var bottomMargin: Double { feed == .rearSlot ? Printer.rearSlotBottomMargin : 0 }

    /// Explains why this sheet, feed and layout can't print together, or nil when they can.
    func problem(sheet: SheetSize, borderless: Bool) -> String? {
        if feed == .rearSlot && !sheet.rearSlot {
            return "The rear slot can't take \(sheet.name) sheets. Pick another feed."
        }
        if borderless && feed == .rearSlot {
            return "Borderless isn't available from the rear slot. Pick another feed or layout."
        }
        if borderless && !sheet.borderless {
            return "The \(Printer.model) driver has no borderless \(sheet.name). Use Fit or Custom instead."
        }
        return nil
    }
}

// MARK: - Black and white photo mode

/// Epson's black and white photo settings the app offers. The rest of the driver's controls (brightness,
/// contrast, shadow and highlight tonality, density) stay at the driver's defaults; brightness and contrast
/// are the app's own sliders, applied before the image is sent.
struct BlackAndWhite: Equatable {
    var toning: Toning = .neutral
    var tone: BWTone = .darker

    /// EPIJ_ClTn. "Current Settings" (255) is left out: it depends on the printer's panel.
    enum Toning: String, CaseIterable, Identifiable {
        case neutral, cool, warm, sepia
        var id: String { rawValue }
        var code: String {
            switch self {
            case .neutral: return "0"
            case .cool: return "1"
            case .warm: return "2"
            case .sepia: return "3"
            }
        }
        var label: String { rawValue.capitalized }
    }

    /// EPIJ_MoGm. The driver's default is Darker.
    enum BWTone: String, CaseIterable, Identifiable {
        case darkest, darker, dark, normal, light
        var id: String { rawValue }
        var code: String {
            switch self {
            case .darkest: return "0"
            case .darker: return "1"
            case .dark: return "2"
            case .normal: return "3"
            case .light: return "4"
            }
        }
        var label: String { rawValue.capitalized }
    }
}
