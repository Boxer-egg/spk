import SwiftUI

struct ShortcutsSettingsView: View {
    @ObservedObject var settings = SettingsManager.shared

    private static let keys = ["Fn", "Left Ctrl", "Left Option", "Right Option"]

    var body: some View {
        SettingsPane {
            Section {
                PickerSettingRow(
                    title: localized("shortcuts.triggerKey"),
                    systemImage: "keyboard",
                    selection: $settings.triggerKey
                ) {
                    ForEach(Self.keys, id: \.self) { key in
                        Text(key).tag(key)
                    }
                }

                Toggle(isOn: $settings.isHoldToSpeak) {
                    SettingLabel(
                        title: localized("shortcuts.holdToSpeak"),
                        systemImage: "hand.tap",
                        subtitle: settings.isHoldToSpeak
                            ? localized("shortcuts.hold.subtitle")
                            : localized("shortcuts.toggle.subtitle"))
                }
            } header: {
                Text(localized("shortcuts.title"))
            } footer: {
                FormFooter(text: settings.isHoldToSpeak
                    ? localized("shortcuts.hint.hold").replacingOccurrences(of: "\n", with: " ")
                    : localized("shortcuts.hint.toggle").replacingOccurrences(of: "\n", with: " "))
            }

            Section {
                SettingRow(
                    title: localized("shortcuts.currentKey"),
                    systemImage: KeyCapView.symbol(for: settings.triggerKey)
                ) {
                    KeyCapView(key: settings.triggerKey)
                }

                Toggle(isOn: $settings.isAntiMisclickEnabled) {
                    SettingLabel(
                        title: localized("general.antimisclick.title"),
                        systemImage: "shield",
                        subtitle: localized("general.antimisclick.subtitle"))
                }
                .disabled(!settings.isHoldToSpeak)
            } header: {
                Text(localized("shortcuts.behavior"))
            }
        }
    }
}
