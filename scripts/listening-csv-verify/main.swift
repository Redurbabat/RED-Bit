import Foundation

// Regressionstest für den CSV-Export der Hörstatistik.
var failures = 0
func expect(_ condition: Bool, _ message: String) {
    if !condition { failures += 1; print("FAIL", message) }
}

expect(ListeningCSVExport.field("Hallo") == "Hallo", "einfaches Feld bleibt unverändert")
expect(ListeningCSVExport.field("A;B") == "\"A;B\"", "Semikolon wird in Anführungszeichen gesetzt")
expect(ListeningCSVExport.field("Sag \"Hi\"") == "\"Sag \"\"Hi\"\"\"", "Anführungszeichen werden verdoppelt")
expect(ListeningCSVExport.field("Zeile\nzwei") == "\"Zeile\nzwei\"", "Zeilenumbruch wird eingeschlossen")

let later = PlayEvent(trackId: "b", title: "Zweiter; Titel", artist: "Künstler", album: nil, art: nil,
                      start: 1_700_000_100_000, end: 0, ms: 10_000, duration: 200)
let earlier = PlayEvent(trackId: "a", title: "Erster", artist: "Ä", album: "Album", art: nil,
                        start: 1_700_000_000_000, end: 0, ms: 190_000, duration: 200)
let csv = ListeningCSVExport.csv(from: [later, earlier])
let lines = csv.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
expect(lines.count == 3, "Kopfzeile plus zwei Wiedergaben, war \(lines.count)")
expect(lines.first?.hasPrefix("Datum;Uhrzeit;Titel") == true, "deutsche Kopfzeile")
expect(lines.count > 1 && lines[1].contains(";Erster;"), "nach Zeit sortiert, früheste zuerst")
expect(lines.count > 1 && lines[1].hasSuffix(";ja;nein"), "ganz gehört, nicht übersprungen")
expect(lines.count > 2 && lines[2].contains("\"Zweiter; Titel\""), "Titel mit Semikolon eingeschlossen")
expect(lines.count > 2 && lines[2].hasSuffix(";nein;ja"), "übersprungen erkannt")
expect(csv.hasSuffix("\n"), "endet mit Zeilenumbruch")

if failures > 0 { exit(1) }
print("CSV-Export: 11 Prüfungen bestanden.")
