import Foundation

/// Text for the Study History window: session / tag durations and when a session ended.
/// Kept out of the SwiftUI view so the formatting can be unit-tested.
public enum StudyFormatting {
    /// `1h 5m`, `25m`, `<1m` for anything under a minute, `0m` for nothing recorded.
    public static func durationText(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let mins = (seconds % 3600) / 60
        if hours > 0 { return "\(hours)h \(mins)m" }
        if mins == 0 && seconds > 0 { return "<1m" }
        return "\(mins)m"
    }

    /// Time only for today's sessions, date and time for older ones (year added outside `now`'s
    /// year). `calendar` / `timeZone` default to the user's; tests pass fixed ones.
    @MainActor
    public static func endedAtText(
        _ date: Date,
        now: Date,
        language: ResolvedLanguage,
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String {
        formatter(template: endedAtTemplate(date, now: now, calendar: calendar), language: language, timeZone: timeZone)
            .string(from: date)
    }

    @MainActor
    public static func endedAtText(
        _ date: Date,
        now: Date,
        english: Bool,
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String {
        endedAtText(date, now: now, language: english ? .english : .zhHans, calendar: calendar, timeZone: timeZone)
    }

    /// The `DateFormatter` template `endedAtText` uses: `HHmm` today, `MMMdHHmm` this year,
    /// `yMMMdHHmm` otherwise.
    public static func endedAtTemplate(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let sameDay = calendar.isDate(date, inSameDayAs: now)
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return sameDay ? "HHmm" : (sameYear ? "MMMdHHmm" : "yMMMdHHmm")
    }

    /// The history list redraws several times a second while the timer runs; formatters are built
    /// once per language / template / time zone instead of once per row per redraw.
    @MainActor private static var formatterCache: [String: DateFormatter] = [:]

    /// The locale dates are written in for the in-app language (not the macOS one), so month
    /// names match the rest of the UI.
    public static func localeIdentifier(for language: ResolvedLanguage) -> String {
        switch language {
        case .english: return "en_US"
        case .zhHans: return "zh_Hans_CN"
        case .zhHant: return "zh_Hant_TW"
        case .japanese: return "ja_JP"
        case .french: return "fr_FR"
        case .spanish: return "es_ES"
        case .korean: return "ko_KR"
        }
    }

    @MainActor
    private static func formatter(template: String, language: ResolvedLanguage, timeZone zone: TimeZone) -> DateFormatter {
        let localeId = localeIdentifier(for: language)
        let key = "\(localeId)|\(template)|\(zone.identifier)"
        if let cached = formatterCache[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: localeId)
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatterCache[key] = formatter
        return formatter
    }
}
