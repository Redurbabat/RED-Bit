import Foundation

/// Refrain-Markierungen für den Fortschrittsbalken, aus getimten Lyrics.
///
/// Eine Zeile gilt als wiederholt, wenn ihr Text (ohne Groß- und
/// Kleinschreibung, Akzente und Satzzeichen, mindestens acht Zeichen)
/// mehrmals im Song vorkommt. Jeder Block aufeinanderfolgender wiederholter
/// Zeilen ergibt eine Marke an seinem Anfang. Marken, die weniger als acht
/// Sekunden auseinanderliegen, werden zusammengelegt; höchstens acht.
///
/// Nur Foundation, damit die CI die Regel ohne SwiftUI prüfen kann.
enum ChorusMarks {
    struct Line {
        let ms: Double
        let text: String
    }

    /// Anteile 0…1 der Songdauer, an denen ein wiederholter Block beginnt.
    static func fractions(_ lines: [Line], durationMs: Double) -> [Double] {
        guard durationMs > 0 else { return [] }
        let timed = lines.filter { $0.ms > 0 }
        guard timed.count >= 4 else { return [] }
        let keys = timed.map { normalized($0.text) }
        var counts: [String: Int] = [:]
        for key in keys where key.count >= 8 { counts[key, default: 0] += 1 }
        var marks: [Double] = []
        var previousRepeated = false
        for (index, line) in timed.enumerated() {
            let repeated = (counts[keys[index]] ?? 0) >= 2
            if repeated && !previousRepeated {
                if let last = marks.last, line.ms - last < 8_000 {
                    // zu nah an der vorigen Marke
                } else {
                    marks.append(line.ms)
                }
            }
            previousRepeated = repeated
        }
        return marks
            .prefix(8)
            .map { min(1, max(0, $0 / durationMs)) }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
