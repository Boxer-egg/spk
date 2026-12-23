import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var settings = SettingsManager.shared
    @State private var devices: [AudioDevice] = []

    var body: some View {
        SettingsPane {
            Section {
                PickerSettingRow(
                    title: localized("menu.inputDevice"),
                    systemImage: "mic",
                    selection: $settings.selectedInputDeviceUID
                ) {
                    Text(localized("menu.inputDevice.systemDefault")).tag("")
                    if !devices.isEmpty {
                        Divider()
                    }
                    ForEach(devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                    if !settings.selectedInputDeviceUID.isEmpty,
                        !devices.contains(where: { $0.uid == settings.selectedInputDeviceUID })
                    {
                        Text(settings.selectedInputDeviceUID).tag(settings.selectedInputDeviceUID)
                    }
                }

                PickerSettingRow(
                    title: localized("menu.language"),
                    systemImage: "globe",
                    selection: $settings.selectedLanguage
                ) {
                    ForEach(Language.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
            } header: {
                Text(localized("settings.section.input"))
            }

            Section {
                Toggle(isOn: $settings.isCopyToClipboardEnabled) {
                    SettingLabel(
                        title: localized("general.clipboard.title"),
                        systemImage: "doc.on.clipboard",
                        subtitle: localized("general.clipboard.subtitle"))
                }

                Toggle(isOn: $settings.isHistoryEnabled) {
                    SettingLabel(
                        title: localized("general.history.title"),
                        systemImage: "clock",
                        subtitle: localized("general.history.subtitle"))
                }

                if settings.isHistoryEnabled {
                    Toggle(isOn: $settings.isHistoryAudioEnabled) {
                        SettingLabel(
                            title: localized("general.history.audio.title"),
                            systemImage: "waveform.circle",
                            subtitle: localized("general.history.audio.subtitle"))
                    }
                }
            } header: {
                Text(localized("settings.section.output"))
            }
        }
        .onAppear {
            devices = AudioDeviceManager.shared.enumerateInputDevices()
        }
    }
}
