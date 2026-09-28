import AtelierCore
import Foundation

/// Where exports go: the app's Documents directory, which the Files app shows under the app's name.
enum CaptureFiles {
    /// `Documents/<prefix>-<yyyy-MM-dd'T'HHmmss><suffix>.<extension>`.
    static func url(prefix: String, date: Date, suffix: String = "", extension fileExtension: String) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmss"
        return documents.appendingPathComponent(
            "\(prefix)-\(formatter.string(from: date))\(suffix).\(fileExtension)")
    }
}

/// Runs the Mac's extractor on an export right away, so a bad capture shows up before leaving the room.
enum ExtractionCheck {
    static func summary(_ extract: () throws -> ExtractedRoom) -> String {
        do {
            let extracted = try extract()
            let room = extracted.room
            let warnings = extracted.log.warnings
            var lines = [
                "Extraction check: \(room.walls.count) walls, \(room.openings.count) openings, "
                    + "\(warnings.count) warning(s)."
            ]
            lines += ExtractionSummary.lines(extracted)
            for passage in extracted.log.possiblePassages ?? [] {
                lines.append(
                    "Possible passage on \(passage.wallID): a \(ExtractionSummary.length(passage.width)) gap "
                        + "\(ExtractionSummary.length(passage.offset)) from the wall's start was closed as wall.")
            }
            if !extracted.log.isComplete {
                lines.append("Incomplete: the extractor had to fill in geometry.")
            }
            lines += warnings.map { "Warning: \($0.subject): \($0.message)" }
            return lines.joined(separator: "\n")
        } catch {
            return "Extraction check failed: \(error)"
        }
    }
}
