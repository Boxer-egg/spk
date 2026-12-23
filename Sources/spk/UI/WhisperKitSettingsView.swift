import SwiftUI

/// WhisperKit model picker and status, rendered as rows inside the Speech
/// pane's grouped `Form`.
struct WhisperKitSettingsView: View {
    @ObservedObject var settings = SettingsManager.shared
    @ObservedObject var modelManager = WhisperKitModelManager.shared

    var body: some View {
        Section {
            PickerSettingRow(
                title: localized("whisperkit.model"),
                systemImage: "cube.box",
                selection: $settings.whisperKitModelName
            ) {
                ForEach(WhisperKitModelManager.availableModels, id: \.name) { model in
                    Text(model.label).tag(model.name)
                }
            }

            SettingRow(
                title: localized("whisperkit.status"),
                systemImage: "memorychip",
                subtitle: statusTitle
            ) {
                HStack(spacing: 10) {
                    if modelManager.state == .loading {
                        ProgressView(value: modelManager.downloadProgress)
                            .progressViewStyle(.linear)
                            .frame(width: 80)
                    }
                    if !WhisperKitModelManager.isModelDownloaded(name: settings.whisperKitModelName)
                        || modelManager.state != .ready
                    {
                        Button(action: loadModel) {
                            Label(
                                WhisperKitModelManager.isModelDownloaded(name: settings.whisperKitModelName)
                                    ? localized("whisperkit.load")
                                    : localized("whisperkit.download"),
                                systemImage: WhisperKitModelManager.isModelDownloaded(
                                    name: settings.whisperKitModelName)
                                    ? "arrow.clockwise" : "icloud.and.arrow.down")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(modelManager.state == .loading)
                    }
                }
            }
        } header: {
            Text("WhisperKit")
        } footer: {
            FormFooter(text: modelManager.error?.localizedDescription ?? localized("whisperkit.footer"))
        }
    }

    private var statusTitle: String {
        switch modelManager.state {
        case .idle: return localized("whisperkit.state.idle")
        case .loading: return "\(localized("whisperkit.state.loading")) \(Int(modelManager.downloadProgress * 100))%"
        case .ready: return localized("whisperkit.state.ready")
        case .error: return localized("whisperkit.state.error")
        }
    }

    private func loadModel() {
        Task {
            await modelManager.loadModel(name: settings.whisperKitModelName)
        }
    }
}
