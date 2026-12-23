import SwiftUI

struct SpeechSettingsView: View {
    @ObservedObject var settings = SettingsManager.shared

    var body: some View {
        SettingsPane {
            Section {
                PickerSettingRow(
                    title: localized("speech.engine.title"),
                    systemImage: "waveform.badge.mic",
                    selection: $settings.selectedSpeechProvider
                ) {
                    Text("Apple Speech").tag("apple")
                    Text("豆包 (ByteDance)").tag("doubao")
                    Text("通义 (Alibaba)").tag("tongyi")
                    Text("Whisper (OpenAI)").tag("whisper")
                    Text("WhisperKit (本地)").tag("whisperkit")
                }
            } header: {
                Text(localized("speech.engine.title"))
            }

            if settings.selectedSpeechProvider == "doubao" {
                Section {
                    TextFieldSettingRow(title: "App ID", systemImage: "number", text: $settings.doubaoAppId)
                    TextFieldSettingRow(
                        title: "Access Token", systemImage: "key",
                        isSecure: true, text: $settings.doubaoAccessToken)
                } header: {
                    Text("豆包语音识别")
                }
            }

            if settings.selectedSpeechProvider == "tongyi" {
                Section {
                    TextFieldSettingRow(
                        title: "API Key", systemImage: "key",
                        isSecure: true, text: $settings.tongyiApiKey)
                } header: {
                    Text("通义语音识别")
                }
            }

            if settings.selectedSpeechProvider == "whisper" {
                Section {
                    TextFieldSettingRow(
                        title: "API Key", systemImage: "key",
                        isSecure: true, text: $settings.whisperApiKey)
                } header: {
                    Text("Whisper")
                }
            }

            if settings.selectedSpeechProvider == "whisperkit" {
                WhisperKitSettingsView()
            }

            Section {
                Toggle(isOn: $settings.isFillerRemovalEnabled) {
                    SettingLabel(
                        title: localized("general.cleanup.title"),
                        systemImage: "text.badge.minus",
                        subtitle: localized("general.cleanup.subtitle"))
                }

                HStack {
                    SettingLabel(
                        title: localized("general.vocabulary.title"),
                        systemImage: "character.book.closed",
                        subtitle: localized("general.vocabulary.subtitle")
                    )
                    Spacer()
                    Button(localized("dict.manageShort")) {
                        DictionaryManagerWindowController.shared.show()
                    }
                }
            } header: {
                Text(localized("settings.section.textCleanup"))
            } footer: {
                FormFooter(text: localized("dict.speechFooter"))
            }
        }
    }
}
