import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Controls

/// The paper menu, Edit… and the printer media it is paired with. Shared by photo and zine mode.
struct PaperPicker: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        HStack {
            Picker("Paper", selection: $s.paperID) {
                ForEach(s.visiblePapers) { p in
                    Text(p.name).tag(p.id)
                }
            }
            .labelsHidden()
            SettingsButton(title: "Edit…", tab: .papers)
                .help("Choose which papers are listed and pair each with a printer media type")
        }
        if let p = s.selectedPaper {
            Text("Printer media: \(Printer.mediaName(p.mediaCode))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Where the paper is loaded (ET-8550), remembered per paper. Nothing on printers with one feed.
struct FeedPicker: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        if !Printer.feeds.isEmpty {
            Picker("Feed", selection: Binding(get: { s.feed }, set: { s.feed = $0 })) {
                ForEach(Printer.feeds) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.menu)
            Text(s.feed.note)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The settings scroll; the print button, copies and quality stay pinned below them so the main action is
/// always on screen, whatever the window height.
struct ControlsPane: View {
    @EnvironmentObject var s: AppState

    private let numberFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    imageInfo
                    paperSection
                    sheetSection
                    Divider().opacity(0.6)
                    layoutSection
                    Divider().opacity(0.6)
                    colorSection
                    if s.isPDF {
                        Divider().opacity(0.6)
                        pagesSection
                    }
                    Divider().opacity(0.6)
                    extrasSection
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
            }
            Divider()
            printFooter
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .background(s.palette.bg.opacity(0.6))
        }
        .background(s.palette.panel)
    }

    // MARK: sections

    private var paperSection: some View {
        section("Paper") { PaperPicker() }
    }

    private var sheetSection: some View {
        section("Sheet") {
            // Like the Paper row: the sizes, then Sizes… to choose which are listed. Buttons only while
            // the names fit beside it; a long list or long names get a menu.
            let names = s.visibleSheets.map(\.name)
            let asButtons = names.count <= 4 && names.joined().count <= 20
            HStack {
                if asButtons {
                    Picker("Sheet size", selection: $s.sheetID) {
                        ForEach(s.visibleSheets) { sh in
                            Text(sh.name).tag(sh.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: 8)
                } else {
                    Picker("Sheet size", selection: $s.sheetID) {
                        ForEach(s.visibleSheets) { sh in
                            Text(sh.name).tag(sh.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                SettingsButton(title: "Sizes…", tab: .sheets)
                    .help("Choose which sheet sizes are listed")
            }
            FeedPicker()
            if let problem = s.feedProblem {
                note(problem, color: s.palette.warning)
            } else if s.layout?.autoBorderless == true {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Reaches the paper's edge, so it prints borderless.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if Printer.borderlessExtra == 0 { InfoButton(text: Self.borderlessTrim).controlSize(.small) }
                }
            }
            Picker("Orientation", selection: $s.orientation) {
                ForEach(PaperOrientation.allCases) { o in
                    Text(o.label).tag(o)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private static let borderlessTrim = "Epson enlarges a borderless page slightly, so a few millimeters are trimmed off the edges that touch the paper's edge."

    private var layoutSection: some View {
        section("Layout") {
            Picker("Layout", selection: Binding(get: { s.mode.choice },
                                                set: { if $0 != s.mode.choice { s.mode = $0 } })) {
                ForEach(LayoutMode.choices) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if s.mode.choice == .fill {
                SwitchRow(title: "Borderless",
                          isOn: Binding(get: { s.mode == .bleed }, set: { s.mode = $0 ? .bleed : .fill }),
                          help: "Prints to the paper's edge with the printer's borderless setting, with no white border",
                          info: Printer.borderlessExtra == 0 ? Self.borderlessTrim : nil)
            }

            if s.mode != .bleed {
                HStack {
                    Text("Border")
                    if !s.cropMarks && (s.mode == .fit || s.mode == .fill) {
                        InfoButton(text: "Border is the white edge from the paper's edge to the photo\(Printer.marginNote).")
                    }
                    Slider(value: borderBinding, in: 0...(LayoutEngine.maxBorderInches * s.unitFactor))
                        .accessibilityLabel("Border")
                    TextField("Border", value: borderBinding, format: numberFormat)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 50)
                    Text(s.unitName)
                }
            }
            if s.mode == .custom {
                if s.customFrame == nil {
                    HStack {
                        Text("Scale")
                        TextField("Scale", value: scaleBinding, format: numberFormat)
                            .labelsHidden()
                            .monospacedDigit()
                            .frame(width: 70)
                        Text("%")
                    }
                }
                HStack {
                    Text("W")
                    TextField("Width", value: widthBinding, format: numberFormat)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 60)
                    Text("H")
                    TextField("Height", value: heightBinding, format: numberFormat)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 60)
                    Text(s.unitName)
                    Spacer(minLength: 0)
                    Toggle("Keep ratio", isOn: keepRatioBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    if s.customFrame != nil {
                        InfoButton(text: "The photo covers this size and the rest is cropped. Drag the photo to pick which part is kept.")
                    }
                }
            }
            if s.mode == .half {
                Picker("Half", selection: $s.halfPosition) {
                    ForEach(HalfPosition.allCases) { h in
                        Text(h.label).tag(h)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack {
                    Text("W")
                    TextField("Width", value: halfWidthBinding, format: numberFormat)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 60)
                    Text("H")
                    TextField("Height", value: halfHeightBinding, format: numberFormat)
                        .labelsHidden()
                        .monospacedDigit()
                        .frame(width: 60)
                    Text(s.unitName)
                    Spacer(minLength: 0)
                    Button("Fill half") { s.halfSize = 0 }
                        .controlSize(.small)
                        .disabled(s.halfSize == 0)
                    InfoButton(text: "Leaves the other half free for a second print of the same size, at least \(halfGapText) away.")
                }
            }
            if s.mode == .fit || s.mode.choice == .fill || s.mode == .custom {
                // After the photo was dragged (Fill), no square shows as chosen; pressing one snaps to it.
                let dragged = s.crop != nil && s.mode.choice == .fill
                HStack(alignment: .top, spacing: 14) {
                    AnchorGrid(selected: dragged ? nil : (s.hAlign, s.vAlign)) { h, v in
                        s.hAlign = h
                        s.vAlign = v
                        if s.mode != .custom { s.crop = nil }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Position")
                        Text(dragged ? "Dragged. Pick a square to snap back."
                                     : "\(s.vAlign.label), \(s.hAlign.label.lowercased())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if s.mode.choice == .fill || s.customFrame != nil {
                            Text("Drag the photo to choose what is cropped.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            SwitchRow(title: "Crop marks", isOn: $s.cropMarks,
                      help: "Draws trim marks at the outer edge of the border",
                      info: s.mode == .bleed ? nil
                          : (s.border > 0 ? "Marks sit at the outer edge of the border, so you trim there."
                                          : "Add a border above and the marks will sit at its outer edge."))
                .disabled(s.mode == .bleed)
        }
    }

    private var colorSection: some View {
        section("Color") {
            Picker("Color mode", selection: Binding(get: { s.blackAndWhite }, set: { s.chooseBlackAndWhite($0) })) {
                Text("Color").tag(false)
                Text("Black & White").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if s.bwAuto && s.blackAndWhite {
                Text("Chosen because this photo is black and white.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if s.blackAndWhite {
                blackAndWhiteControls
            } else {
                colorControls
            }

            HStack(spacing: 4) {
                subhead("Adjust")
                InfoButton(text: "Brightness and contrast keep pure black and white put. Everything here applies to the print, the preview and the soft proof.")
                    .controlSize(.small)
                Spacer()
                Button("Reset all") { s.brightness = 0; s.contrast = 0; s.saturation = 0 }
                    .controlSize(.small)
                    .disabled(s.blackAndWhite ? s.tone.withoutSaturation.isNeutral : s.tone.isNeutral)
            }
            ToneSlider(title: "Brightness", value: $s.brightness)
            ToneSlider(title: "Contrast", value: $s.contrast)
            if !s.blackAndWhite {
                ToneSlider(title: "Saturation", value: $s.saturation)
            }
        }
    }

    @ViewBuilder private var colorControls: some View {
        Picker("Rendering intent", selection: $s.intent) {
            ForEach(Intent.allCases) { i in
                Text(i.label).tag(i)
            }
        }
        .labelsHidden()
        GamutAdviceView()
        SwitchRow(title: "Black point compensation", isOn: $s.blackPoint,
                  help: "Maps the photo's darkest black to the paper's darkest black so shadows keep their detail")

        subhead("Preview")
        SwitchRow(title: "Soft proof", isOn: $s.softProof,
                  help: "Shows the photo on screen as the chosen paper and intent will render it, using the same conversion as the print")
        if s.softProof {
            SwitchRow(title: "Simulate paper white and black", isOn: $s.simulatePaper,
                      help: "Keeps the paper's own white and black instead of mapping them to screen white and black",
                      indent: true,
                      info: "Keeps the paper's own white and black instead of mapping them to screen white and black. Matte papers look flatter and a little warmer, like the real print.")
        }
        SwitchRow(title: "Highlight colors it can't print", isOn: $s.showGamut,
                  help: "Paints the out-of-gamut colors on the page preview, using the paper and intent chosen here")
    }

    @ViewBuilder private var blackAndWhiteControls: some View {
        HStack(spacing: 4) {
            Text("Epson \(Printer.blackAndWhiteName)")
                .font(.caption)
                .foregroundStyle(.secondary)
            InfoButton(text: "The driver makes the black and white itself and prints it mostly with the gray and black inks, which gives neutral grays and smooth tones. The paper profile and rendering intent aren't used; the media type still is.")
                .controlSize(.small)
        }
        HStack {
            Text("Toning")
            Spacer(minLength: 8)
            Picker("Toning", selection: $s.bwToning) {
                ForEach(BlackAndWhite.Toning.allCases) { x in
                    Text(x.label).tag(x)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        HStack {
            Text("Tone")
            InfoButton(text: "The driver's tone curve. Darker is Epson's default; Normal and Light open up the shadows.")
                .controlSize(.small)
            Spacer(minLength: 8)
            Picker("Tone", selection: $s.bwTone) {
                ForEach(BlackAndWhite.BWTone.allCases) { x in
                    Text(x.label).tag(x)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private var pagesSection: some View {
        section("Pages") {
            HStack(spacing: 10) {
                Button { s.goToPage(s.pdfPage - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(s.pdfPage <= 1)
                    .accessibilityLabel("Previous page")
                Text("Page \(s.pdfPage) of \(s.pdfPageCount)")
                    .monospacedDigit()
                    .frame(minWidth: 110)
                Button { s.goToPage(s.pdfPage + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(s.pdfPage >= s.pdfPageCount)
                    .accessibilityLabel("Next page")
                Spacer(minLength: 0)
            }
            HStack {
                Text("Print pages")
                TextField("All", text: $s.pdfRange)
                    .textFieldStyle(.roundedBorder)
            }
            Picker("Page filter", selection: $s.pdfFilter) {
                ForEach(PageFilter.allCases) { f in Text(f.label).tag(f) }
            }
            .pickerStyle(.segmented).labelsHidden()
            SwitchRow(title: "Last page first", isOn: $s.pdfReverse)
            if let error = s.pageSelection.error {
                note(error, color: s.palette.warning)
            } else {
                Text("Pages: \(s.selectedPages.isEmpty ? "none" : "\(s.selectedPages.count) selected")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var extrasSection: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Printer.extras) { x in
                    SwitchRow(title: x.label,
                              isOn: Binding(get: { s.flag(x.key, default: x.defaultValue) },
                                            set: { s.setFlag(x.key, $0) }))
                }
                Text(Printer.extrasNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
        } label: {
            Text("Extras (this paper)")
                .font(.caption.weight(.semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
        }
    }

    // MARK: footer

    private var printFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !s.isPDF {
                    Stepper(value: $s.copies, in: 1...20) {
                        Text("Copies ") + Text("\(s.copies)").monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                Picker("Quality", selection: $s.printQuality) {
                    ForEach(PrintQuality.allCases, id: \.self) { q in
                        Text(q.label).tag(q)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("\(s.printQuality.note) · driver color management off")
            }
            HStack(spacing: 8) {
                Button { s.startPrint(dryRun: false) } label: {
                    HStack(spacing: 8) {
                        if s.sendState == .sending {
                            ProgressView().controlSize(.small)
                        } else if s.sendState == .sent {
                            Image(systemName: "checkmark")
                        }
                        Text(printButtonTitle)
                    }
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!s.canPrint)
                Button { s.startPrint(dryRun: true) } label: {
                    Image(systemName: "doc.viewfinder")
                        .font(.title3)
                        .padding(.vertical, 8)
                }
                .controlSize(.large)
                .disabled(!s.canPrint)
                .help(s.isPDF ? "Preview the pages as they will print" : "Preview the print as a PDF")
                .accessibilityLabel(s.isPDF ? "Preview pages" : "Preview PDF")
            }
            if let progress = s.pdfProgress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Stop", role: .destructive) { s.stopPDFPrint() }
                        .controlSize(.small)
                }
            }
            if let last = s.logText.components(separatedBy: "\n")
                .last(where: { !$0.isEmpty && !$0.hasPrefix("lp ") }) {
                // Just the latest plain-language message; the full detail lives on the Log tab.
                Button { s.toggleLog() } label: {
                    Text(last)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help("Open the log for the full details (Cmd-L)")
            }
        }
    }

    // MARK: pieces

    private var imageInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(s.imageURL.map { $0.displayName + "." + $0.pathExtension } ?? "No image")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            if s.imageURL != nil {
                Text("\(Int(s.pixelSize.width)) × \(Int(s.pixelSize.height)) px · \(Int(s.sourceDPI)) ppi · \(s.sourceProfileName)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                if s.showDateTaken { dateTakenLine }
            }
        }
    }

    private var printButtonTitle: String {
        switch s.sendState {
        case .sending: return s.isPDF ? "Printing…" : "Sending…"
        case .sent: return "Sent to printer"
        case .idle:
            if s.isPDF {
                let n = s.selectedPages.count
                return n == 1 ? "Print 1 page" : "Print \(n) pages"
            }
            return s.copies > 1 ? "Print \(s.copies) copies" : "Print"
        }
    }

    /// The date the photo was taken, to write on the back of the print. Same style as the line above it.
    @ViewBuilder private var dateTakenLine: some View {
        if let d = s.dateTaken {
            Text("Taken \(d.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .help("Photo taken \(d.formatted(date: .long, time: .shortened))")
        } else if !s.isPDF {
            Text("No capture date in this file")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("This file has no capture date in its metadata")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(color)
    }

    private func subhead(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }

    private var halfWidthBinding: Binding<Double> { halfSideBinding(width: true) }
    private var halfHeightBinding: Binding<Double> { halfSideBinding(width: false) }

    /// One side of the half-sheet photo. Typing either side sets the other from the photo's shape.
    private func halfSideBinding(width: Bool) -> Binding<Double> {
        Binding(get: {
                    guard let r = s.layout?.rect else { return 0 }
                    return Double(width ? r.width : r.height) / 72 * s.unitFactor
                },
                set: { v in
                    let side = Double(width ? s.pixelSize.width : s.pixelSize.height)
                    let long = Double(max(s.pixelSize.width, s.pixelSize.height))
                    guard v > 0, side > 0, let r = s.layout?.rect else { return }
                    // Leaving the field without a real change keeps "fill" as it is.
                    let shown = Double(width ? r.width : r.height) / 72 * s.unitFactor
                    if abs(v - shown) < 0.006 { return }
                    s.halfSize = v / s.unitFactor * long / side
                })
    }

    private var scaleBinding: Binding<Double> {
        Binding(get: { s.customScale * 100 },
                set: { v in if v > 0 { s.customScale = v / 100 } })
    }

    private var borderBinding: Binding<Double> {
        Binding(get: { s.border * s.unitFactor },
                set: { v in s.border = max(0, v) / s.unitFactor })
    }

    private var halfGapText: String {
        let inches = s.cropMarks ? LayoutEngine.halfGapWithMarks(markScale: s.selectedSheet.markScale) / 72 : LayoutEngine.halfGap / 72
        return s.useCM ? String(format: "%.1f cm", inches * 2.54) : String(format: "%.2g in", inches)
    }

    /// The photo's size at the current scale, inches.
    private var scaledSize: CGSize {
        CGSize(width: Double(s.pixelSize.width) / max(s.sourceDPI, 1) * s.customScale,
               height: Double(s.pixelSize.height) / max(s.sourceDPI, 1) * s.customScale)
    }

    /// Off: W and H are set apart and the photo is cropped to them, starting from its current size.
    /// Back on: the photo returns to its own ratio, as wide as the frame was.
    private var keepRatioBinding: Binding<Bool> {
        Binding(get: { s.customFrame == nil },
                set: { keep in
                    if keep {
                        if let f = s.customFrame, s.pixelSize.width > 0 {
                            s.customScale = Double(f.width) * s.sourceDPI / Double(s.pixelSize.width)
                        }
                        s.customFrame = nil
                    } else {
                        s.customFrame = scaledSize
                    }
                    s.crop = nil
                })
    }

    private var widthBinding: Binding<Double> {
        Binding(get: { Double(s.customFrame?.width ?? scaledSize.width) * s.unitFactor },
                set: { v in
                    if v > 0, let f = s.customFrame {
                        s.customFrame = CGSize(width: v / s.unitFactor, height: f.height)
                    } else if v > 0, s.pixelSize.width > 0 {
                        s.customScale = (v / s.unitFactor) * s.sourceDPI / Double(s.pixelSize.width)
                    }
                })
    }

    private var heightBinding: Binding<Double> {
        Binding(get: { Double(s.customFrame?.height ?? scaledSize.height) * s.unitFactor },
                set: { v in
                    if v > 0, let f = s.customFrame {
                        s.customFrame = CGSize(width: f.width, height: v / s.unitFactor)
                    } else if v > 0, s.pixelSize.height > 0 {
                        s.customScale = (v / s.unitFactor) * s.sourceDPI / Double(s.pixelSize.height)
                    }
                })
    }
}

// MARK: - Gamut suggestion

struct GamutAdviceView: View {
    @EnvironmentObject var s: AppState

    /// A calm note about colors this paper can't print. It only looks like a warning when those colors
    /// move a lot (an average shift of 10 or more, where the difference is obvious). There's no Auto-fit:
    /// lowering saturation for the whole photo dulled colors that printed fine.
    var body: some View {
        if let tip = s.gamutTip, let r = s.gamutReport {
            let strong = r.meanShift >= 10
            let pct = r.outFraction * 100
            let pctText = pct < 10 ? String(format: "%.1f%%", pct) : String(format: "%.0f%%", pct)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: strong ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(strong ? s.palette.warning : Color.secondary)
                    Text("About \(pctText) of this photo is outside what this paper can print. Relative keeps everything else exact; Perceptual compresses all colors to fit." + (strong ? " Those colors move a lot here, so compare both with Preview PDF." : ""))
                        .font(.caption)
                        .foregroundStyle(strong ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if let target = tip.suggest {
                        Button("Use \(target.label)") { s.intent = target }
                    }
                    if !s.showGamut {
                        Button("Show where") { s.showGamut = true }
                    }
                }
                .controlSize(.small)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(s.palette.tile))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(strong ? s.palette.warning.opacity(0.6) : Color.clear, lineWidth: 1))
        }
    }
}

/// One -50...50 tone slider: name and value on top, the slider full width below.
struct ToneSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title)
                Spacer()
                Text(String(format: "%+d", Int(value.rounded())))
                    .monospacedDigit()
                    .foregroundStyle(value == 0 ? .secondary : .primary)
                Button { value = 0 } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(value == 0)
                .help("Reset \(title.lowercased())")
            }
            Slider(value: $value, in: Tone.range, step: 1)
                .controlSize(.small)
        }
    }
}
