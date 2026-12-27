import SwiftUI

struct APISettingsView: View {
    @ObservedObject var settings = SettingsManager.shared

    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false

    @State private var errorMessage: APIErrorPresenter.Message?
    @State private var successMessage: String?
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
                statusFooter
            }
        }
        .onAppear {
            if fetchedModels.isEmpty && canFetch {
                fetchModels()
            }
        }
        .onChange(of: settings.apiKey) {
            errorMessage = nil
            successMessage = nil
            scheduleAutoFetch()
        }
        .onChange(of: settings.apiBaseURL) {
            errorMessage = nil
            successMessage = nil
            scheduleAutoFetch()
        }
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
            // Manual fallback stays available and editable whenever models have
            // not been fetched (or provider doesn't support GET /models).
            TextFieldSettingRow(
                title: localized("api.model"),
                systemImage: "cpu",
                placeholder: "deepseek-chat",
                text: $settings.model
            )
        }
    }

    @ViewBuilder
    private var statusFooter: some View {
        if let error = errorMessage {
            // GOV.UK style: message placed next to the related controls, plain
            // summary + next step, raw technical detail as secondary line.
            VStack(alignment: .leading, spacing: 4) {
                Label(error.summary, systemImage: "exclamationmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.primary)
                Text(error.hint)
                    .font(.callout)
                    .foregroundStyle(Color(nsColor: SpkTextColors.secondaryLabel))
                    .fixedSize(horizontal: false, vertical: true)
                Text(error.detail)
                    .font(.footnote)
                    .foregroundStyle(Color(nsColor: SpkTextColors.secondaryLabel))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 6)
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.red.opacity(0.85))
                    .frame(width: 3)
            }
        } else if let success = successMessage {
            Label(success, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(SpkBrand.accent)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            FormFooter(text: localized("api.footer"))
        }
    }

    private var canFetch: Bool {
        !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        errorMessage = nil
        successMessage = nil
        fetchGeneration += 1
        let generation = fetchGeneration
        LLMManager.shared.fetchModels(apiBaseURL: settings.apiBaseURL, apiKey: settings.apiKey) { result in
            guard generation == fetchGeneration else { return }
            isFetchingModels = false
            switch result {
            case .success(let models):
                fetchedModels = models
                if models.isEmpty {
                    errorMessage = APIErrorPresenter.emptyModelsMessage()
                } else if !models.contains(settings.model), let first = models.first {
                    settings.model = first
                }
            case .failure(let error):
                // Keep user-entered fields intact (GOV.UK).
                errorMessage = APIErrorPresenter.message(for: error)
            }
        }
    }

    private func testConnection() {
        isTesting = true
        errorMessage = nil
        successMessage = nil
        let start = Date()
        LLMManager.shared.testConnection { result in
            DispatchQueue.main.async {
                isTesting = false
                testDuration = Date().timeIntervalSince(start)
                switch result {
                case .success:
                    successMessage = String(
                        format: localized("api.status.time"),
                        localized("api.status.success"),
                        String(format: "%.2f", testDuration))
                case .failure(let error):
                    errorMessage = APIErrorPresenter.message(for: error)
                }
            }
        }
    }
}
