import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, shortcuts, speech, api, dictionary

    var title: String {
        switch self {
        case .general: return localized("settings.tab.general")
        case .shortcuts: return localized("settings.tab.shortcuts")
        case .speech: return localized("settings.tab.speech")
        case .api: return localized("settings.tab.api")
        case .dictionary: return localized("settings.tab.dictionary")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .speech: return "waveform"
        case .api: return "network"
        case .dictionary: return "character.book.closed"
        }
    }

    var width: CGFloat {
        switch self {
        case .dictionary: return 560
        default: return 480
        }
    }

    var view: AnyView {
        switch self {
        case .general: return AnyView(GeneralSettingsView())
        case .shortcuts: return AnyView(ShortcutsSettingsView())
        case .speech: return AnyView(SpeechSettingsView())
        case .api: return AnyView(APISettingsView())
        case .dictionary: return AnyView(DictionarySettingsView())
        }
    }
}
