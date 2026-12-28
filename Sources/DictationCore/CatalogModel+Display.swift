import Foundation

extension CatalogModel {
    /// "English", "English, French", or "25 languages" when the list is long.
    public func languageSummary(locale: Locale = Locale(identifier: "en")) -> String {
        if languages.count > 3 { return "\(languages.count) languages" }
        return languages
            .map { locale.localizedString(forLanguageCode: $0) ?? $0 }
            .joined(separator: ", ")
    }

    /// Show which runtime will handle the selected file, alongside its format and language.
    public func detailLine(locale: Locale = Locale(identifier: "en")) -> String {
        [backend == .transcribe ? SpeechBackend.transcribe.name : "", quant, license, languageSummary(locale: locale)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
