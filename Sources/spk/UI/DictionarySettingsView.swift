import SwiftUI

/// Common dictionary management inside Settings (compact 560pt pane); full
/// manager window lives behind the bottom button.
struct DictionarySettingsView: View {
    @ObservedObject private var store = DictionaryStore.shared

    enum Segment: String, CaseIterable {
        case rules, terms, learn
    }

    @State private var segment: Segment = .rules
    @State private var search = ""
    @State private var sourceInput = ""
    @State private var targetInput = ""
    @State private var termInput = ""
    @State private var errorMessage: String?

    var body: some View {
        SettingsPane(width: 560) {
            Section {
                Picker("", selection: $segment) {
                    Text(localized("dict.segment.rules")).tag(Segment.rules)
                    Text(localized("dict.segment.terms")).tag(Segment.terms)
                    Text(localized("dict.segment.learn")).tag(Segment.learn)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            switch segment {
            case .rules:
                composerSection
                searchSection
                rulesSection
            case .terms:
                termComposerSection
                searchSection
                termsSection
            case .learn:
                learnSettingsSection
                recentEventsSection
            }

            Section {
                HStack {
                    Spacer()
                    Button(action: { DictionaryManagerWindowController.shared.show() }) {
                        Text(localized("menu.dictionaryManager"))
                    }
                }
            }
        }
    }

    private var composerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(text: $sourceInput, prompt: Text(localized("dict.placeholder.sources")), label: {
                        Text(localized("dict.placeholder.sources"))
                    })
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addRule)

                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField(text: $targetInput, prompt: Text(localized("dict.placeholder.target")), label: {
                        Text(localized("dict.placeholder.target"))
                    })
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    .onSubmit(addRule)

                    Button(action: addRule) {
                        Text(localized("dict.add"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sourceInput.trimmingCharacters(in: .whitespaces).isEmpty || targetInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text(localized("dict.addRuleHeader"))
        } footer: {
            FormFooter(text: localized("dict.sourcesHint"))
        }
    }

    private var termComposerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(text: $termInput, prompt: Text(localized("dict.placeholder.terms")), label: {
                        Text(localized("dict.placeholder.terms"))
                    })
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addTerms)

                    Button(action: addTerms) {
                        Text(localized("dict.add"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(termInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text(localized("dict.segment.terms"))
        }
    }

    private var searchSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(text: $search, prompt: Text(localized("dict.search")), label: { Text("Search") })
                    .labelsHidden()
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

    private var rulesSection: some View {
        Section {
            if filteredRules.isEmpty {
                Text(store.rules.isEmpty ? localized("dict.emptyRules") : localized("dict.noResults"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredRules) { rule in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("\(rule.sources.joined(separator: ", ")) → \(rule.target)")
                                    .font(.callout)
                                    .lineLimit(1)
                                if rule.source == .autoLearn {
                                    Text(localized("dict.autoBadge"))
                                        .font(.caption2)
                                        .foregroundStyle(SpkBrand.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(SpkBrand.accent.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        Button(action: { store.deleteRule(id: rule.id) }) {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                                .frame(
                                    width: Contrast.minTargetSize, height: Contrast.minTargetSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(localized("dict.delete"))

                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { store.toggleRule(id: rule.id, isEnabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .frame(minHeight: Contrast.minTargetSize)
                    }
                }
            }
        } header: {
            Text("\(localized("dict.segment.rules")) (\(store.rules.count))")
        }
    }

    private var termsSection: some View {
        Section {
            if filteredTerms.isEmpty {
                Text(store.terms.isEmpty ? localized("dict.emptyTerms") : localized("dict.noResults"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredTerms) { item in
                    HStack(spacing: 8) {
                        Text(item.term)
                            .font(.callout)
                            .lineLimit(1)
                        if item.source == .autoLearn {
                            Text(localized("dict.autoBadge"))
                                .font(.caption2)
                                .foregroundStyle(SpkBrand.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(SpkBrand.accent.opacity(0.12), in: Capsule())
                        }
                        Spacer(minLength: 8)
                        Button(action: { store.deleteTerm(id: item.id) }) {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                                .frame(
                                    width: Contrast.minTargetSize, height: Contrast.minTargetSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(localized("dict.delete"))

                        Toggle("", isOn: Binding(
                            get: { item.isEnabled },
                            set: { store.toggleTerm(id: item.id, isEnabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .frame(minHeight: Contrast.minTargetSize)
                    }
                }
            }
        } header: {
            Text("\(localized("dict.segment.terms")) (\(store.terms.count))")
        }
    }

    private var learnSettingsSection: some View {
        Section {
            Toggle(isOn: $store.autoLearnEnabled) {
                SettingLabel(
                    title: localized("dict.autoLearn.title"),
                    systemImage: "sparkles",
                    subtitle: localized("dict.autoLearn.subtitle"))
            }

            Toggle(isOn: $store.aiJudgeEnabled) {
                SettingLabel(
                    title: localized("dict.aiJudge.title"),
                    systemImage: "brain.head.profile",
                    subtitle: localized("dict.aiJudge.subtitle"))
            }

            PickerSettingRow(
                title: localized("dict.observationWindow"),
                systemImage: "clock",
                selection: $store.autoLearnObservationSeconds
            ) {
                Text("30s").tag(30)
                Text("60s").tag(60)
                Text("120s").tag(120)
            }
        } header: {
            Text(localized("dict.segment.learn"))
        } footer: {
            FormFooter(text: localized("dict.autoLearn.footer"))
        }
    }

    private var recentEventsSection: some View {
        Section {
            if store.events.isEmpty {
                Text(localized("dict.events.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.events.prefix(12)) { event in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.summary)
                                .font(.callout)
                                .lineLimit(1)
                            Text(event.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if event.isUndone {
                            Text(localized("toast.undone"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Button(localized("toast.undo")) {
                                store.undo(learningEventID: event.id)
                            }
                        }
                    }
                }
            }
        } header: {
            Text(localized("dict.events.title"))
        }
    }

    private func addRule() {
        do {
            _ = try store.addRule(sourcesRaw: sourceInput, targetRaw: targetInput)
            sourceInput = ""
            targetInput = ""
            errorMessage = nil
        } catch let error as DictionaryStoreError {
            errorMessage = dictionaryErrorText(error)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addTerms() {
        do {
            _ = try store.addTermsBulk(termInput)
            termInput = ""
            errorMessage = nil
        } catch let error as DictionaryStoreError {
            errorMessage = dictionaryErrorText(error)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func dictionaryErrorText(_ error: DictionaryStoreError) -> String {
        switch error {
        case .invalidInput: return localized("dict.error.invalid")
        case .tooLong: return localized("dict.error.tooLong")
        case .duplicate: return localized("dict.error.duplicate")
        case .conflict(let target): return String(format: localized("dict.error.conflict"), target)
        }
    }
}
