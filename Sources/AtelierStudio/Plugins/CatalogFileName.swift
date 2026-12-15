import Foundation

/// The names of the catalog files the host writes: `yyyyMMdd-HHmmss.catalog.jsonl`, in UTC, so names sort in time order
/// and the newest is the greatest (decision 917). A file with any other name is the owner's and is never touched.
public enum CatalogFileName {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// The name for a file fetched at `date`: `20261215-061500.catalog.jsonl`. Two files in one second are the
    /// caller's to avoid; the runner never writes twice in a second.
    public static func name(for date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "-" + pad(c.hour, 2) + pad(c.minute, 2)
            + pad(c.second, 2) + PluginSource.fileSuffix
    }

    /// The date a name encodes, or `nil` for a name this scheme did not write.
    public static func date(of file: String) -> Date? {
        guard file.hasSuffix(PluginSource.fileSuffix) else { return nil }
        let stem = file.dropLast(PluginSource.fileSuffix.count)
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 6,
            (parts[0] + parts[1]).allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        func number(_ text: Substring, _ range: Range<Int>) -> Int {
            let start = text.index(text.startIndex, offsetBy: range.lowerBound)
            let end = text.index(text.startIndex, offsetBy: range.upperBound)
            return Int(text[start..<end]) ?? 0
        }
        let components = DateComponents(
            year: number(parts[0], 0..<4), month: number(parts[0], 4..<6), day: number(parts[0], 6..<8),
            hour: number(parts[1], 0..<2), minute: number(parts[1], 2..<4), second: number(parts[1], 4..<6))
        guard let date = utc.date(from: components) else { return nil }
        // A name such as `20261345-250000` rolls over into a real date; it is not one this scheme wrote.
        let back = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard back.year == components.year, back.month == components.month, back.day == components.day,
            back.hour == components.hour, back.minute == components.minute, back.second == components.second
        else { return nil }
        return date
    }

    /// Deletes every dated file in `folder` but the newest `keeping`, and returns how many went. A file this scheme did
    /// not name stays.
    @discardableResult
    public static func prune(in folder: URL, keeping: Int) throws -> Int {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { date(of: $0) != nil }.sorted()
        guard names.count > keeping else { return 0 }
        let doomed = names.dropLast(max(0, keeping))
        for name in doomed { try FileManager.default.removeItem(at: folder.appending(path: name)) }
        return doomed.count
    }
}
