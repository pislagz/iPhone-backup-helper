import Foundation

/// "Last backup: Today at 20:04 · 48.2 GB" for the device row. Pure; `now`, calendar and locale are injected.
public enum LastBackupText {
    public static func when(
        _ date: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let date else { return "never" }
        let time = DateFormatter()
        time.locale = locale
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        let clock = time.string(from: date)

        if calendar.isDate(date, inSameDayAs: now) { return "Today at \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday at \(clock)" }

        let day = DateFormatter()
        day.locale = locale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        day.setLocalizedDateFormatFromTemplate(sameYear ? "d MMM" : "d MMM yyyy")
        return "\(day.string(from: date)) at \(clock)"
    }

    /// Date without the time, for "No backup since 30 Nov": "today", "yesterday", "30 Nov", "30 Nov 2025".
    public static func day(
        _ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        let day = DateFormatter()
        day.locale = locale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        day.setLocalizedDateFormatFromTemplate(sameYear ? "d MMM" : "d MMM yyyy")
        return day.string(from: date)
    }

    public static func size(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public static func line(
        date: Date?, size: Int64?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        var text = "Last backup: " + when(date, now: now, calendar: calendar, locale: locale)
        if let size = Self.size(size) { text += " · " + size }
        return text
    }
}
