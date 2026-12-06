import AtelierCore
import Foundation

/// The names designer and critic results are saved under (decision 372): the style and the run's start in local time,
/// such as `japandi-20261205-1432`, then `-2`, `-3`, … past the names taken. Every name is a valid variant stem, so its
/// file is named as the layout.
public enum DesignVariantName {
    /// The longest name: a variant file's stem.
    public static let maximumLength = 80

    /// `<profile-id or none>-<yyyyMMdd>-<HHmm>` in `timeZone`, then `-2`, `-3`, … past the names in `taken`.
    public static func make(profileID: String?, at date: Date, timeZone: TimeZone, taken: Set<String>) -> String {
        unique(
            head: Slug.base(of: profileID ?? "none", fallback: "none"), tail: "-" + stamp(date, timeZone: timeZone),
            taken: taken)
    }

    /// `<chosen>-critic-<yyyyMMdd>-<HHmm>`, `chosen` cut from its end so the name fits `maximumLength` characters,
    /// then `-2`, `-3`, … past the names in `taken`.
    public static func critique(chosen: String, at date: Date, timeZone: TimeZone, taken: Set<String>) -> String {
        unique(
            head: Slug.base(of: chosen, fallback: "layout"), tail: "-critic-" + stamp(date, timeZone: timeZone),
            taken: taken)
    }

    /// `yyyyMMdd-HHmm` in `timeZone`, Gregorian, with Western digits whatever the locale.
    static func stamp(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        return String(format: "%04d", parts.year ?? 0) + two(parts.month) + two(parts.day) + "-" + two(parts.hour)
            + two(parts.minute)
    }

    /// `head + tail` when free, else the first free `head + tail + "-2"`, `"-3"`, …, `head` cut from its end so each
    /// fits `maximumLength`, so the time is never cut.
    private static func unique(head: String, tail: String, taken: Set<String>) -> String {
        var number = 1
        while true {
            let suffix = number == 1 ? "" : "-\(number)"
            var cut = String(head.prefix(max(1, maximumLength - tail.count - suffix.count)))
            while cut.hasSuffix("-") { cut.removeLast() }
            let candidate = cut + tail + suffix
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }
}
