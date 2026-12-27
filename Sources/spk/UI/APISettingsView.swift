import SwiftUI

struct APISettingsView: View {
    @ObservedObject var settings = SettingsManager.shared

    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false
    @State private var modelError: String?

    @State private var testStatus: String = ""
    @State private var isTesting: Bool = false
    @State private var testDuration: TimeInterval = 0

    @State private var debounceTask: Task<Void, Never>?
    @State private var fetchGeneration = 0

    private var modelOptions: [String] {
        if !settings.model.isEmpty, !fetchedModels.contains(settings.model) {
            return [settings.model] + fetchedModels
        }
        return fetchedModels
    }

    var body: some View {
        SettingsPane {
            Section {
                Toggle(isOn: $settings.isLLMEnabled) {
                    SettingLabel(
                        title: localized("general.llm.title"),
                        systemImage: "sparkles",
                        subtitle: localized("general.llm.subtitle"))
                }
            }

            Section {
                TextFieldSettingRow(
                    title: localized("api.baseURL"),
                    systemImage: "link",
                    placeholder: "https://api.openai.com/v1",
                    text: $settings.apiBaseURL
                )

                TextFieldSettingRow(
                    title: localized("api.key"),
                    systemImage: "key",
                    placeholder: "sk-…",
                    isSecure: true,
                    text: $settings.apiKey
                )

                modelRow

                HStack(spacing: 10) {
                    if isFetchingModels {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 18, height: 18)
                    }
                    Spacer(minLength: 8)
                    Button(action: { fetchModels() }) {
                        Text(fetchedModels.isEmpty ? localized("api.models.fetch") : localized("api.models.refresh"))
                    }
                    .disabled(!canFetch || isFetchingModels)

                    Button(action: testConnection) {
                        Label(localized("api.test"), systemImage: "bolt.horizontal.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting || settings.apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text(localized("api.title"))
            } footer: {
                FormFooter(text: footerText)
            }
        }
        .onAppear {
            if fetchedModels.isEmpty && canFetch {
                fetchModels()
            }
        }
        .onChange(of: settings.apiKey) { scheduleAutoFetch() }
        .onChange(of: settings.apiBaseURL) { scheduleAutoFetch() }
    }

    @ViewBuilder
    private var modelRow: some View {
        if !fetchedModels.isEmpty {
            PickerSettingRow(
                title: localized("api.model"),
                systemImage: "cpu",
                selection: $settings.model
            ) {
                ForEach(modelOptions, id: \.self) { model in
                    Text(model).tag(model)
                }
            }
        } else {
            SettingRow(
                title: localized("api.model"),
                systemImage: "cpu",
                subtitle: modelError == nil ? localized("api.models.hint") : nil
            ) {
                Text(isFetchingModels ? localized("api.models.loading") : (modelError != nil ? "—" : settings.model))
                    .font(.callout)
                    .foregroundStyle(Color(nsColor: SpkTextColors.secondaryLabel))
                    .lineLimit(1)
            }
        }
    }

    private var canFetch: Bool {
        !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var footerText: String {
        if let modelError, !modelError.isEmpty {
            return String(format: localized("api.models.error"), modelError)
        }
        if !testStatus.isEmpty {
            if testStatus.contains(localized("api.status.success")) {
                let time = String(format: "%.2f", testDuration)
                return String(format: localized("api.status.time"), testStatus, time)
            }
            return testStatus
        }
        return localized("api.footer")
    }

    private func scheduleAutoFetch() {
        debounceTask?.cancel()
        guard canFetch else { return }
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            fetchModels()
        }
    }

    private func fetchModels() {
        guard canFetch, !isFetchingModels else { return }
        isFetchingModels = true
        modelError = nil
        testStatus = ""
        fetchGeneration += 1
        let generation = fetchGeneration
        LLMManager.shared.fetchModels(apiBaseURL: settings.apiBaseURL, apiKey: settings.apiKey) { result in
            guard generation == fetchGeneration else { return }
            isFetchingModels = false
            switch result {
            case .success(let models):
                fetchedModels = models
                if models.isEmpty {
                    modelError = localized("api.models.emptyList")
                } else if !models.contains(settings.model), let first = models.first {
                    settings.model = first
                }
            case .failure(let error):
                modelError = error.localizedDescription
            }
        }
    }

    private func testConnection() {
        isTesting = true
        testStatus = ""
        modelError = nil
        let start = Date()
        LLMManager.shared.testConnection { result in
            DispatchQueue.main.async {
                isTesting = false
                testDuration = Date().timeIntervalSince(start)
                switch result {
                case .success:
                    testStatus = localized("api.status.success")
                case .failure(let error):
                    testStatus = String(format: localized("api.status.error"), error.localizedDescription)
                }
            }
        }
    }
}
