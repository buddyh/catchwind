import Foundation

extension CatalogModel {
    /// "English", "English, French", or "25 languages" when the list is long.
    public func languageSummary(locale: Locale = Locale(identifier: "en")) -> String {
        if languages.count > 3 { return "\(languages.count) languages" }
        return languages
            .map { locale.localizedString(forLanguageCode: $0) ?? $0 }
            .joined(separator: ", ")
    }

    /// One line for the Settings model list, e.g. "Q8_0 · Apache-2.0 · English".
    public func detailLine(locale: Locale = Locale(identifier: "en")) -> String {
        [quant, license, languageSummary(locale: locale)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
