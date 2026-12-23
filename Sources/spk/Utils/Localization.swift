import Foundation

private func stringInBundle(_ key: String, in bundle: Bundle, language: String) -> String? {
    guard let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "\(language).lproj"),
          let dict = NSDictionary(contentsOfFile: path) as? [String: String]
    else { return nil }
    return dict[key]
}

func localized(_ key: String) -> String {
    let bundle = Bundle.module
    let preferred = Locale.preferredLanguages
    let available = bundle.localizations
    let matched = Bundle.preferredLocalizations(from: available, forPreferences: preferred)
    let lang = matched.first ?? "en"

    if let value = stringInBundle(key, in: bundle, language: lang) {
        return value
    }
    if lang != "en", let value = stringInBundle(key, in: bundle, language: "en") {
        return value
    }
    return key
}
