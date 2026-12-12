import SwiftUI
import UniformTypeIdentifiers

/// Alle Wiedergaben als CSV-Datei, zum Öffnen in Numbers oder Excel.
/// Eine Zeile pro Abspielvorgang: Datum, Uhrzeit, Titel, Künstler, Album,
/// gehörte Sekunden, Titellänge, bis zum Ende gehört, übersprungen.
/// Spaltennamen deutsch, Trennzeichen Semikolon (deutsches Excel).
enum ListeningCSVExport {
    static func csv(from events: [PlayEvent]) -> String {
        let date = Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)
        let time = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        var lines = ["Datum;Uhrzeit;Titel;Künstler;Album;Gehört (s);Länge (s);Ganz gehört;Übersprungen"]
        for event in events.sorted(by: { $0.start < $1.start }) {
            let start = event.startDate
            lines.append([
                start.formatted(date),
                start.formatted(time),
                field(event.title),
                field(event.artist),
                field(event.album ?? ""),
                String(Int((event.ms / 1000).rounded())),
                String(Int(event.duration.rounded())),
                event.completed ? "ja" : "nein",
                event.skipped ? "ja" : "nein",
            ].joined(separator: ";"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Setzt Felder mit Trennzeichen, Anführungszeichen oder Umbruch in
    /// Anführungszeichen und verdoppelt enthaltene.
    static func field(_ value: String) -> String {
        guard value.contains(where: { $0 == ";" || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Teilbare CSV-Datei; wird erst beim Teilen erzeugt.
struct ListeningCSVFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { _ in
            let csv = await MainActor.run { ListeningCSVExport.csv(from: PlayHistoryLog.shared.allEvents()) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("RED-Bit-Wiedergaben.csv")
            // BOM, damit Excel die Umlaute als UTF-8 erkennt.
            try Data(("\u{FEFF}" + csv).utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
