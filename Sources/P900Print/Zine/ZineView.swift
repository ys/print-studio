import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The print area with a Photo | Zine switch above it when the app was built with --zine. Without the
/// flag it shows `photo` and nothing else.
struct ZineSwitchboard<Photo: View>: View {
    @ObservedObject private var zine = ZineState.shared
    @EnvironmentObject var s: AppState
    @ViewBuilder var photo: () -> Photo

    var body: some View {
        if AppConfig.zine {
            VStack(spacing: 0) {
                Picker("Mode", selection: $zine.active) {
                    Text("Photo").tag(false)
                    Text("Zine").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Mode")
                .frame(width: 180)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(s.palette.panel)
                .overlay(alignment: .bottom) { Divider() }
                if zine.active { ZineView() } else { photo() }
            }
        } else {
            photo()
        }
    }
}

struct ZineView: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var z = ZineState.shared

    var body: some View {
        HStack(spacing: 0) {
            ZineSheetsPane()
                .frame(minWidth: 440)
            Divider()
            ZinePanel()
                .frame(width: 380)
        }
        .onChange(of: s.paperID) { _ in z.rebuild() }
        .onChange(of: s.feed) { _ in z.rebuild() }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { z.handleDrop($0) }
    }
}

// MARK: - Sheets preview

struct ZineSheetsPane: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var z = ZineState.shared

    var body: some View {
        Group {
            if z.sourceURL == nil {
                VStack(spacing: 14) {
                    Image(systemName: "book.pages")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Drop a zine PDF here")
                        .font(.title3)
                    Text("Single pages, \(z.format.pageName), exported with bleed.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Open…") { z.openPanel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(s.palette.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .padding(40)
            } else if z.sheets.isEmpty {
                VStack(spacing: 10) {
                    if z.building {
                        ProgressView()
                        Text("Imposing…").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Fix the errors on the right to see the sheets.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(z.sheets) { sheet in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(z.format.usesSignatures
                                     ? "Sheet \(sheet.index) · signature \(sheet.signature)\(sheet.nest == 0 ? ", outside sheet" : "")"
                                     : !sheet.carries.isEmpty
                                     ? "Sheet \(sheet.index) · zine sheet\(sheet.carries.count == 1 ? "" : "s") \(sheet.carries.map(String.init).joined(separator: " and "))"
                                     : "Sheet \(sheet.index)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(alignment: .top, spacing: 14) {
                                    side("Front", sheet.front, sheet.frontLabels)
                                    side("Back", sheet.back, sheet.backLabels)
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .background(s.palette.pane)
    }

    private func side(_ title: String, _ image: NSImage?, _ labels: [ZineSheetPreview.Label]) -> some View {
        let ratio = image.map { $0.size.width / max($0.size.height, 1) } ?? (210.0 / 297.0)
        return VStack(spacing: 4) {
            ZStack {
                Rectangle().fill(Color.white)
                if let img = image {
                    Image(nsImage: img).resizable().interpolation(.high)
                }
                GeometryReader { geo in
                    ForEach(Array(labels.enumerated()), id: \.offset) { _, l in
                        Text(l.text)
                            .font(.system(size: l.text == "blank" ? 11 : 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .position(x: l.rect.minX * geo.size.width + 26, y: l.rect.minY * geo.size.height + 18)
                    }
                    // The fold, and for A6 the cut across the middle.
                    Path { p in
                        if z.format.foldAcross {
                            p.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                            p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                        } else {
                            p.move(to: CGPoint(x: geo.size.width / 2, y: 0))
                            p.addLine(to: CGPoint(x: geo.size.width / 2, y: geo.size.height))
                        }
                    }
                    .stroke(s.palette.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    if !z.format.foldAcross {
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                            p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                        }
                        .stroke(s.palette.accent.opacity(0.9), lineWidth: 1)
                    }
                }
            }
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: 260)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Panel

struct ZinePanel: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var z = ZineState.shared

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    fileSection
                    section("Format") {
                        Picker("Format", selection: $z.format) {
                            ForEach(ZineFormat.allCases) { f in Text(f.label).tag(f) }
                        }
                        .labelsHidden()
                        formatOptions
                    }
                    section("Paper") { PaperPicker() }
                    section("Color") {
                        Picker("Color", selection: $z.blackAndWhite) {
                            Text("Color").tag(false)
                            Text("Black and white").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(!z.canPrintBlackAndWhite)
                        if z.sourceURL == nil {
                            note("Black and white is offered when every page of the zine is black and white.")
                        } else if let color = z.colorPages {
                            if color.isEmpty {
                                note(z.blackAndWhite
                                     ? "\(Printer.blackAndWhiteName): the driver prints the pages with its gray inks. Toning and tone are photo mode's (\(s.bwToning.rawValue), \(s.bwTone.label.lowercased()))."
                                     : "Every page is black and white, so \(Printer.blackAndWhiteName) is available. Color uses the paper profile and intent from photo mode.")
                            } else {
                                note("Color, with the paper profile and intent from photo mode. Black and white needs every page in black and white; \(ZineValidation.pageList(Set(color))) \(color.count == 1 ? "has" : "have") color.")
                            }
                        } else {
                            note("Checking the pages for color…")
                        }
                    }
                    section("Sheet") {
                        Text("A4, fed portrait")
                            .font(.callout)
                        FeedPicker()
                        Toggle("Borderless", isOn: $z.borderless)
                        Text(z.borderless
                             ? "Pages run to the paper's edge using the PDF's bleed. The fold edge never uses bleed."
                             : "Pages are scaled to fit inside the printer's margins. Bleed is not used.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let p = z.problem { warning(p) }
                    }
                    section("Two-sided") {
                        note("Backs first, then fronts. Each pass prints the last sheet first, so it ends at the bottom of the stack and the cover ends on top.")
                        note("Then turn the stack over \(z.flipsOnLongEdge ? "left to right, like a book page" : "top to bottom"). Print the test sheet to confirm. Back side (\(z.backTurned ? "turned 180°" : "same way")) is in Settings > Printer.")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
            }
            Divider()
            footer
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .background(s.palette.bg.opacity(0.6))
        }
        .background(s.palette.panel)
    }

    @ViewBuilder private var formatOptions: some View {
        if z.format.usesSignatures {
            Stepper(value: $z.sheetsPerSignature, in: 1...12) {
                Text("Sheets per signature ") + Text("\(z.sheetsPerSignature)").monospacedDigit()
                    + Text(" (\(z.sheetsPerSignature * 4) pages)").foregroundColor(.secondary)
            }
            note("Each signature folds on its own. Stack them in order and sew through the folds. The last one takes the sheets left over.")
        }
        if z.format == .a6Single {
            note("Two sheets of the zine on each A4. Cut the whole stack along the solid line, put the top pile on the bottom pile, fold each sheet on the dashed line and nest them, sheet 1 outside.")
        }
        if z.format == .a6TwoUp {
            note("Each sheet carries the zine twice. Cut along the solid line, then fold each half on the dashed line.")
        }
        Stepper(value: $z.creepMM, in: 0...3, step: 0.1) {
            Text("Creep ") + Text(z.creepMM == 0 ? "off" : "\(ZineValidation.fmt(z.creepMM)) mm").monospacedDigit()
        }
        note("For thicker zines: moves the pages of the inner sheets toward the fold, up to this much on the centre sheet\(z.format.usesSignatures ? " of each signature" : "").")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var fileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(z.sourceURL.map { $0.lastPathComponent } ?? "No zine")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if z.sourceURL != nil {
                    Button("Open…") { z.openPanel() }.controlSize(.small)
                    if let u = z.imposedURL {
                        Button { NSWorkspace.shared.open(u) } label: { Image(systemName: "doc.viewfinder") }
                            .controlSize(.small)
                            .help("Open the imposed sheets in Preview")
                            .accessibilityLabel("Open imposed PDF")
                    }
                }
            }
            if let r = z.report {
                ForEach(r.checks) { c in checkRow(c) }
                if r.blanksNeeded > 0 && !z.addBlanks {
                    Button("Add \(r.blanksNeeded) blank page\(r.blanksNeeded == 1 ? "" : "s")") { z.addBlanks = true }
                        .controlSize(.small)
                    Text(ZineValidation.blankDescription(sourcePages: r.pageCount, format: z.format))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if z.building {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func checkRow(_ c: ZineCheck) -> some View {
        let (icon, color): (String, Color) = {
            switch c.level {
            case .ok: return ("checkmark.circle.fill", s.palette.ok)
            case .warning: return ("exclamationmark.triangle.fill", s.palette.warning)
            case .error: return ("xmark.octagon.fill", s.palette.danger)
            }
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).foregroundStyle(color)
            Text(c.message).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Stepper(value: $z.copies, in: 1...20) {
                    Text("Copies ") + Text("\(z.copies)").monospacedDigit()
                }
                Spacer(minLength: 8)
                Picker("Quality", selection: $s.printQuality) {
                    ForEach(PrintQuality.allCases, id: \.self) { q in Text(q.label).tag(q) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if z.sheetCount > 0 {
                Text("\(z.sheetCount) sheet\(z.sheetCount == 1 ? "" : "s") · \(z.driverLine)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(z.testBackSent ? "Test front" : "Test sheet") {
                    z.print(z.testBackSent ? .testFront : .testBack)
                }
                .help(z.testBackSent
                      ? "Print the front of sheet 1 on the test sheet you just turned over"
                      : "Print the back of sheet 1, then turn it over and print its front")
                Spacer(minLength: 0)
                if z.testBackSent {
                    Button("Start over") { z.testBackSent = false }.controlSize(.small)
                }
            }
            .disabled(!z.canPrint)
            if z.sheetCount > 1 {
                HStack(spacing: 12) {
                    Stepper(value: Binding(get: { z.sheetRange.lowerBound },
                                           set: { z.fromSheet = $0; if z.toSheet < $0 { z.toSheet = $0 } }),
                            in: 1...max(z.sheetCount, 1)) {
                        Text("Sheets ") + Text("\(z.sheetRange.lowerBound)").monospacedDigit()
                    }
                    Stepper(value: Binding(get: { z.sheetRange.upperBound },
                                           set: { z.toSheet = $0; if z.fromSheet > $0 { z.fromSheet = $0 } }),
                            in: 1...max(z.sheetCount, 1)) {
                        Text("to ") + Text("\(z.sheetRange.upperBound)").monospacedDigit()
                            + Text(" of \(z.sheetCount)").foregroundColor(.secondary)
                    }
                    if z.sheetRange != 1...max(z.sheetCount, 1) {
                        Button("All") { z.fromSheet = 1; z.toSheet = Int.max }
                    }
                }
                .controlSize(.small)
                .help("Backs and fronts print only these sheets. Same number twice: one sheet.")
                Text("Backs and fronts print sheet \(z.sheetRange.upperBound) first, down to \(z.sheetRange.lowerBound).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button { z.print(.backs) } label: {
                    Text("Print backs").font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!z.canPrint)
                Button { z.print(.fronts) } label: {
                    Text("Print fronts").font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!z.canPrint)
                .help(z.backsSent ? "Print the fronts on the stack you turned over"
                                  : "Print the fronts, on backs printed earlier and turned over")
            }
            .controlSize(.large)
            if z.backsSent {
                Text(z.flipInstruction(test: false))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            } else if z.testBackSent {
                Text(z.flipInstruction(test: true))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let progress = z.progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Stop", role: .destructive) { z.stopPrinting() }.controlSize(.small)
                }
            }
            if let last = s.logText.components(separatedBy: "\n").last(where: { !$0.isEmpty && !$0.hasPrefix("lp ") }) {
                Button { s.toggleLog() } label: {
                    Text(last)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help("Open the log for the full details (Cmd-L)")
            }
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

    private func warning(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(s.palette.warning)
    }
}


/// Settings > Printer, in zine builds: which way the second side is drawn. Same way unless changed.
struct ZineBackSideSetting: View {
    @ObservedObject private var z = ZineState.shared

    var body: some View {
        Section("Zine") {
            Picker("Back side", selection: Binding(get: { z.backTurned }, set: { z.backTurned = $0 })) {
                Text("Same way").tag(false)
                Text("Turned 180°").tag(true)
            }
            .pickerStyle(.segmented)
            Text("How the side printed second is drawn. If the test sheet comes out upside down on one side, switch it. The turn-over instruction follows it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
