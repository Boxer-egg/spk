import SwiftUI

/// Brand accent from `Assets/Assets.xcassets/AccentColor` (`#01762F` in light
/// mode, `#67AD82` in dark mode). Because it is an asset-catalog accent, both
/// SwiftUI controls and AppKit chrome (toolbar selection, focus rings) share it.
enum SpkBrand {
    static let accent = Color.accentColor
}

/// Short settings pane styled like macOS System Settings and Blurt's panes:
/// grouped inset sections, content-sized height (capped at 560pt), 480pt wide.
struct SettingsPane<Content: View>: View {
    var width: CGFloat = 480
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
            .tint(SpkBrand.accent)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)
    }
}

/// Icon-and-title label every settings row leads with. The icon sits in a fixed
/// 22pt slot so every row's title starts at the same x.
struct SettingLabel: View {
    private static let iconWidth: CGFloat = 22

    var title: String
    var systemImage: String
    var subtitle: String? = nil

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color(nsColor: SpkTextColors.secondaryLabel))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(SpkBrand.accent)
                .frame(width: Self.iconWidth)
        }
    }
}

/// A settings row with a leading icon label and trailing custom content.
/// Toggles and menu pickers should bind `SettingLabel` directly (via
/// `Toggle(isOn:) { SettingLabel }` / `Picker(label:) { SettingLabel }`) so the
/// system aligns their trailing controls to the exact same edge.
struct SettingRow<Trailing: View>: View {
    var title: String
    var systemImage: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack {
            SettingLabel(title: title, systemImage: systemImage, subtitle: subtitle)
            Spacer(minLength: 12)
            trailing()
        }
    }
}

/// A compact menu dropdown row. Inside a grouped `Form`, SwiftUI aligns the
/// trailing `NSPopUpButton` with switch controls on other rows.
struct PickerSettingRow<Value: Hashable, Options: View>: View {
    var title: String
    var systemImage: String
    var subtitle: String? = nil
    @Binding var selection: Value
    @ViewBuilder var options: () -> Options

    var body: some View {
        Picker(selection: $selection) {
            options()
        } label: {
            SettingLabel(title: title, systemImage: systemImage, subtitle: subtitle)
        }
        .pickerStyle(.menu)
        .lineLimit(1)
    }
}

/// A text-entry row with a fixed-width icon-and-label column on the leading
/// edge and a left-aligned text field filling the remaining width. Every row
/// shares the same label column and the same input box edges, and uses `prompt:`
/// (with `labelsHidden`) so placeholder text never becomes a separate Form row
/// label.
struct TextFieldSettingRow: View {
    var title: String
    var systemImage: String
    var placeholder: String = ""
    var isSecure: Bool = false
    @Binding var text: String

    private static let labelColumnWidth: CGFloat = 118

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .foregroundStyle(SpkBrand.accent)
                    .frame(width: 22)
                Text(title)
                    .lineLimit(1)
            }
            .frame(width: Self.labelColumnWidth, alignment: .leading)

            Spacer(minLength: 4)

            Group {
                if isSecure {
                    SecureField(text: $text, prompt: Text(placeholder), label: { Text(title) })
                        .labelsHidden()
                } else {
                    TextField(text: $text, prompt: Text(placeholder), label: { Text(title) })
                        .labelsHidden()
                }
            }
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Secondary caption styled for a grouped `Form` section footer (small, gray,
/// leading-aligned under the group box).
struct FormFooter: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color(nsColor: SpkTextColors.secondaryLabel))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A physical-key glyph drawn as a small raised keycap (Blurt's `KeyCap`).
struct KeyCapView: View {
    var key: String

    static func symbol(for key: String) -> String {
        switch key {
        case "Fn": return "globe"
        case "Left Ctrl": return "control"
        case "Left Option", "Right Option": return "option"
        default: return "keyboard"
        }
    }

    var body: some View {
        let cap = RoundedRectangle(cornerRadius: 5, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: Self.symbol(for: key))
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(key)
        }
        .font(.callout)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            cap.fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
        }
        .overlay(cap.strokeBorder(Color(nsColor: .separatorColor)))
    }
}
