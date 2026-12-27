import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class DictionaryManagerWindowController: NSWindowController {
    static let shared = DictionaryManagerWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = localized("menu.dictionaryManager")
        window.minSize = NSSize(width: 620, height: 420)
        window.contentViewController = NSHostingController(rootView: DictionaryManagerView())
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        showWindow(nil)
        window?.centerIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
    }
}

private extension NSWindow {
    func centerIfNeeded() {
        if !isVisible { center() }
    }
}

private struct DictionaryManagerView: View {
    @ObservedObject private var store = DictionaryStore.shared

    @State private var segment: Int = 0  // 0 rules, 1 terms, 2 history
    @State private var search = ""
    @State private var selectedID: UUID?
    @State private var editorMode: EditorMode?

    enum EditorMode: Identifiable {
        case addRule, editRule(ReplacementRule), addTerm, editTerm(VocabularyTerm)
        var id: String {
            switch self {
            case .addRule: return "addRule"
            case .editRule(let r): return "editRule-" + r.id.uuidString
            case .addTerm: return "addTerm"
            case .editTerm(let t): return "editTerm-" + t.id.uuidString
            }
        }
    }

    private var filteredRules: [ReplacementRule] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.rules }
        return store.rules.filter {
            $0.target.localizedCaseInsensitiveContains(q)
                || $0.sources.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    private var filteredTerms: [VocabularyTerm] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.terms }
        return store.terms.filter { $0.term.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $segment) {
                    Text("\(localized("dict.segment.rules")) (\(store.rules.count))").tag(0)
                    Text("\(localized("dict.segment.terms")) (\(store.terms.count))").tag(1)
                    Text(localized("dict.events.title")).tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)

                if segment != 2 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(text: $search, prompt: Text(localized("dict.search")), label: { Text("Search") })
                            .labelsHidden()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: 260)
                }
                Spacer()
            }
            .padding(14)

            Divider()

            Group {
                if segment == 0 {
                    rulesTable
                } else if segment == 1 {
                    termsTable
                } else {
                    eventsList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                if segment != 2 {
                    Button(localized("dict.add")) { editorMode = segment == 0 ? .addRule : .addTerm }
                    Button(localized("dict.edit")) { editSelected() }
                        .disabled(selectedID == nil)
                    Button(localized("dict.delete")) { deleteSelected() }
                        .disabled(selectedID == nil)
                    Divider().frame(height: 16)
                    Button(localized("dict.import")) { importCSV() }
                    Button(localized("dict.export")) { exportCSV() }
                }
                Spacer()
                Text(countSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .sheet(item: $editorMode) { mode in
            DictionaryEditorSheet(mode: mode) {
                editorMode = nil
            }
        }
        .onChange(of: segment) {
            selectedID = nil
        }
    }

    private var countSummary: String {
        switch segment {
        case 0: return "\(filteredRules.count) 条规则"
        case 1: return "\(filteredTerms.count) 个词"
        default: return ""
        }
    }

    private var rulesTable: some View {
        Table(filteredRules, selection: $selectedID) {
            TableColumn(localized("dict.col.sources")) { r in
                Text(r.sources.joined(separator: ", "))
            }
            TableColumn(localized("dict.col.target")) { r in
                Text(r.target).fontWeight(.medium)
            }
            TableColumn(localized("dict.col.source")) { r in
                Text(sourceText(r.source)).foregroundStyle(.secondary)
            }
            .width(90)
            TableColumn(localized("dict.col.enabled")) { r in
                Toggle("", isOn: Binding(
                    get: { r.isEnabled },
                    set: { store.toggleRule(id: r.id, isEnabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .frame(minWidth: Contrast.minTargetSize, minHeight: Contrast.minTargetSize)
            }
            .width(50)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let rule = store.rules.first(where: { $0.id == id }) {
                Button(localized("dict.edit")) { editorMode = .editRule(rule) }
                Divider()
                Button(localized("dict.delete"), role: .destructive) { store.deleteRule(id: id) }
            }
        }
    }

    private var termsTable: some View {
        Table(filteredTerms, selection: $selectedID) {
            TableColumn(localized("dict.segment.terms")) { t in
                Text(t.term).fontWeight(.medium)
            }
            TableColumn(localized("dict.col.source")) { t in
                Text(sourceText(t.source)).foregroundStyle(.secondary)
            }
            .width(110)
            TableColumn(localized("dict.col.enabled")) { t in
                Toggle("", isOn: Binding(
                    get: { t.isEnabled },
                    set: { store.toggleTerm(id: t.id, isEnabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .frame(minWidth: Contrast.minTargetSize, minHeight: Contrast.minTargetSize)
            }
            .width(50)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let term = store.terms.first(where: { $0.id == id }) {
                Button(localized("dict.edit")) { editorMode = .editTerm(term) }
                Divider()
                Button(localized("dict.delete"), role: .destructive) { store.deleteTerm(id: id) }
            }
        }
    }

    private var eventsList: some View {
        List {
            if store.events.isEmpty {
                Text(localized("dict.events.empty")).foregroundStyle(.secondary)
            } else {
                ForEach(store.events) { ev in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ev.summary)
                            Text(ev.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if ev.isUndone {
                            Text(localized("toast.undone")).foregroundStyle(.secondary)
                        } else {
                            Button(localized("toast.undo")) { store.undo(learningEventID: ev.id) }
                        }
                    }
                }
            }
        }
    }

    private func sourceText(_ s: DictionarySource) -> String {
        switch s {
        case .manual: return localized("dict.source.manual")
        case .autoLearn: return localized("dict.source.auto")
        case .importFile: return localized("dict.source.import")
        }
    }

    private func editSelected() {
        guard let id = selectedID else { return }
        if segment == 0, let r = store.rules.first(where: { $0.id == id }) {
            editorMode = .editRule(r)
        } else if segment == 1, let t = store.terms.first(where: { $0.id == id }) {
            editorMode = .editTerm(t)
        }
    }

    private func deleteSelected() {
        guard let id = selectedID else { return }
        if segment == 0 { store.deleteRule(id: id) } else { store.deleteTerm(id: id) }
        selectedID = nil
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "spk-dictionary.csv"
        panel.allowedContentTypes = UTType(filenameExtension: "csv").map { [$0] } ?? [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let csv = DictionaryCSV.encode(rules: store.rules, terms: store.terms)
        try? ("\u{FEFF}" + csv).write(to: url, atomically: true, encoding: .utf8)
    }

    private func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = UTType(filenameExtension: "csv").map { [$0, .plainText] } ?? [.plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        let parsed = DictionaryCSV.decode(text)
        if let event = store.applyCSVImport(terms: parsed.terms, rules: parsed.rules) {
            VocabularyToastController.shared.showToast(
                title: String(format: localized("dict.importDone"), parsed.terms.count + parsed.rules.count),
                events: [event])
        }
    }
}

private struct DictionaryEditorSheet: View {
    let mode: DictionaryManagerView.EditorMode
    let onClose: () -> Void

    @State private var sourcesRaw = ""
    @State private var targetRaw = ""
    @State private var termRaw = ""
    @State private var errorText: String?

    private var isRule: Bool {
        switch mode {
        case .addRule, .editRule: return true
        case .addTerm, .editTerm: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)

            if isRule {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("dict.editor.sources"))
                    TextField(text: $sourcesRaw, prompt: Text(localized("dict.placeholder.sources")), label: { Text("Sources") })
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    Text(localized("dict.sourcesHint")).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("dict.editor.target"))
                    TextField(text: $targetRaw, prompt: Text(localized("dict.placeholder.target")), label: { Text("Target") })
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("dict.segment.terms"))
                    TextField(text: $termRaw, prompt: Text(localized("dict.placeholder.termSingle")), label: { Text("Term") })
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let errorText {
                Text(errorText).font(.callout).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(localized("dict.cancel")) { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button(localized("dict.save")) { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            switch mode {
            case .editRule(let r):
                sourcesRaw = r.sources.joined(separator: ", ")
                targetRaw = r.target
            case .editTerm(let t):
                termRaw = t.term
            case .addRule, .addTerm:
                break
            }
        }
    }

    private var title: String {
        switch mode {
        case .addRule: return localized("dict.editor.addRule")
        case .editRule: return localized("dict.editor.editRule")
        case .addTerm: return localized("dict.editor.addTerm")
        case .editTerm: return localized("dict.editor.editTerm")
        }
    }

    private func save() {
        let store = DictionaryStore.shared
        do {
            switch mode {
            case .addRule:
                _ = try store.addRule(sourcesRaw: sourcesRaw, targetRaw: targetRaw)
            case .editRule(let r):
                try store.updateRule(id: r.id, sourcesRaw: sourcesRaw, targetRaw: targetRaw)
            case .addTerm:
                _ = try store.addTerm(termRaw)
            case .editTerm(let t):
                try store.updateTerm(id: t.id, termRaw: termRaw)
            }
            onClose()
        } catch let error as DictionaryStoreError {
            switch error {
            case .invalidInput: errorText = localized("dict.error.invalid")
            case .tooLong: errorText = localized("dict.error.tooLong")
            case .duplicate: errorText = localized("dict.error.duplicate")
            case .conflict(let target): errorText = String(format: localized("dict.error.conflict"), target)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
