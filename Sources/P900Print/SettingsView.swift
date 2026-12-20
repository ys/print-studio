import SwiftUI
import AppKit

// MARK: - Settings window (Cmd-,)

/// Everything set once and rarely changed: the paper list, the sheet sizes, the print queue and
/// the checks before printing, units. The Edit… and Sizes… buttons in the controls open it on their tab.
enum SettingsTab: String, Hashable {
    case papers, sheets, printer, general
}

struct SettingsView: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        TabView(selection: $s.settingsTab) {
            PapersList()
                .tabItem { Label("Papers", systemImage: "doc.richtext") }
                .tag(SettingsTab.papers)
            SheetsList()
                .tabItem { Label("Sheet Sizes", systemImage: "rectangle.portrait") }
                .tag(SettingsTab.sheets)
            PrinterSettings()
                .tabItem { Label("Printer", systemImage: "printer") }
                .tag(SettingsTab.printer)
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
        }
        .frame(width: 680, height: 520)
        .background(s.palette.panel)
        .scrollContentBackground(.hidden)
        .tint(s.palette.accent)
        .preferredColorScheme(.dark)
    }
}

struct PrinterSettings: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        Form {
            Section {
                QueuePicker()
            }
            Section("Before printing") {
                Toggle("Warn when the printer's paper setting differs", isOn: $s.checkPaperSize)
                Toggle("Warn about low resolution or heavy crops", isOn: $s.checkPrintSize)
            }
            Section("PDF") {
                Toggle("Multi-page PDF printing", isOn: $s.pdfEnabled)
                Toggle("Tag PDF with paper profile (tested: leave off)", isOn: $s.tagWithPaperProfile)
            }
            if AppConfig.zine { ZineBackSideSetting() }
        }
        .formStyle(.grouped)
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        Form {
            Picker("Units", selection: $s.useCM) {
                Text("Inches").tag(false)
                Text("Centimeters").tag(true)
            }
            .pickerStyle(.segmented)
            Text("Lengths in the controls, and sheet names (4 × 6 or 10 × 15 cm).")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Show date photo taken", isOn: $s.showDateTaken)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Paper list editor

struct PapersList: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppConfig.zine
                 ? "Printer profiles found in your ColorSync folders. Prints and zines each have their own list: tick the papers you use for each, and check that each one is paired with the right printer media type."
                 : "Printer profiles found in your ColorSync folders. Untick the ones you never use, and check that each one is paired with the right printer media type.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if AppConfig.zine {
                HStack(spacing: 0) {
                    Text("Prints").frame(width: 44)
                    Text("Zines").frame(width: 44)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
            }
            List(s.papers) { p in
                HStack {
                    Toggle(AppConfig.zine ? "Show \(p.name) for prints" : "Show \(p.name)",
                           isOn: Binding(get: { !p.hidden }, set: { s.setHidden(p.id, !$0) }))
                        .labelsHidden()
                        .frame(width: AppConfig.zine ? 36 : nil)
                    if AppConfig.zine {
                        Toggle("Show \(p.name) for zines",
                               isOn: Binding(get: { !p.hiddenInZine }, set: { s.setHiddenInZine(p.id, !$0) }))
                            .labelsHidden()
                            .frame(width: 36)
                    }
                    Text(p.name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Picker("Media type for \(p.name)", selection: Binding(get: { p.mediaCode }, set: { s.setMedia(p.id, $0) })) {
                        ForEach(Printer.mediaTypes) { m in
                            Text(m.name).tag(m.code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 250)
                }
            }
        }
        .padding(16)
    }
}

// MARK: - Print queue

/// The print queues on this Mac, with the driver each uses, so an AirPrint queue for the same printer
/// can't be picked by mistake. This printer's queues using Epson's driver come first.
struct QueuePicker: View {
    @EnvironmentObject var s: AppState
    @ViewState private var queues: [QueueChoice] = []

    struct QueueChoice: Identifiable, Hashable {
        let name: String
        let label: String
        var id: String { name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Print queue")
                Picker("Print queue", selection: $s.queue) {
                    ForEach(queues) { q in
                        Text(q.label).tag(q.name)
                    }
                }
                .labelsHidden()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Look for print queues again")
                    .accessibilityLabel("Look for print queues again")
            }
            if Printer.requiresEpsonDriver && !Printer.queueUsesEpsonDriver(s.queue) {
                Text("This queue doesn't use Epson's \(Printer.model) driver, so the app won't print to it. Pick one marked Epson driver.")
                    .font(.caption)
                    .foregroundStyle(s.palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        let found = CUPS.printers()
        func isThisPrinter(_ name: String) -> Bool { name.lowercased().contains(Printer.queueMatch) }
        var list: [(rank: Int, choice: QueueChoice)] = found.map { p in
            let epson = Printer.queueUsesEpsonDriver(p.name)
            let shown = p.info.isEmpty ? p.name : p.info
            let kind = epson ? "Epson driver" : (p.makeAndModel.lowercased().contains("airprint") ? "AirPrint" : "other driver")
            let rank = isThisPrinter(p.name) ? (epson ? 0 : 1) : 2
            return (rank, QueueChoice(name: p.name, label: "\(shown) (\(kind))"))
        }
        // Keep the current choice in the list even if the queue is gone, so the menu shows what is set.
        if !list.contains(where: { $0.choice.name == s.queue }) {
            list.append((3, QueueChoice(name: s.queue, label: "\(s.queue) (not found)")))
        }
        queues = list.sorted { ($0.rank, $0.choice.label) < ($1.rank, $1.choice.label) }.map(\.choice)
    }
}

// MARK: - Sheet size list editor

struct SheetsList: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sizes the \(Printer.model) driver can print. Untick the ones you never use to keep the Sheet picker short.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(SheetSize.all) { sh in
                HStack {
                    Toggle("Show \(sh.name)", isOn: Binding(get: { !s.hiddenSheets.contains(sh.id) },
                                             set: { on in
                                                 if on { s.hiddenSheets.remove(sh.id) } else { s.hiddenSheets.insert(sh.id) }
                                             }))
                        .labelsHidden()
                        // The last size shown can't be hidden.
                        .disabled(!s.hiddenSheets.contains(sh.id) && s.visibleSheets.count == 1)
                    Text(sh.name)
                    Text(sh.dimensions)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !sh.borderless {
                        Text("no borderless")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
    }
}

