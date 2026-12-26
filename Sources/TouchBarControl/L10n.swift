import Foundation

/// Minimal localization helper.
///
/// English source text doubles as the lookup key, so an untranslated or missing
/// entry falls back to English even in unbundled dev builds without `.lproj`
/// resources. Translations live in `Resources/<lang>.lproj/Localizable.strings`
/// and are copied into `Contents/Resources` by the Makefile / dist script.
enum L10n {
    /// Looks up a plain (non-format) string in the current app localization.
    static func t(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: "Localizable")
    }

    /// Looks up a format string and substitutes arguments using the current locale.
    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: Locale.current, arguments: args)
    }
}
