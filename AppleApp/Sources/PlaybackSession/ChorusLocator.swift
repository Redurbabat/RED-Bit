import Foundation

/// Findet den Beginn des Refrains in zeitgestempelten Lyrics.
///
/// Der Refrain ist der Block wiederholter Zeilen, der am häufigsten vorkommt:
/// Zeilen, die mindestens zweimal vorkommen, bilden zusammenhängende Läufe, und
/// der Laufanfang mit den meisten Läufen gilt als Refrain. Reine Funktion ohne
/// Zustand, damit sie ohne Player und ohne UI prüfbar bleibt.
///
/// Beispiel: Die Zeilen „Ha, ha“ und „Hey, hey“ folgen zweimal aufeinander,
/// dann ist der Refrain der Lauf ab „Ha, ha“. Bei `afterMs: 40_000` liefert
/// `chorusStart` daher den nächsten Beginn nach 40 Sekunden, sonst den ersten.
///
/// Ungetaktete Lyrics (alle Zeitstempel 0) oder fehlende Wiederholungen ergeben `nil`.
enum ChorusLocator {
    /// Die Startzeit des Refrains in Millisekunden, nach `afterMs` gewählt.
    ///
    /// - Parameters:
    ///   - lines: Zeilen in Liedreihenfolge mit Zeitstempel in Millisekunden.
    ///   - afterMs: Aktuelle Position. Es wird der nächste Refrainbeginn danach gewählt.
    /// - Returns: Die früheste Startzeit, wenn kein Beginn nach `afterMs` mehr liegt, sonst `nil`
    ///   bei fehlendem Refrain.
    static func chorusStart(lines: [(timeMs: Int64, text: String)], afterMs: Int64) -> Int64? {
        let entries = lines.compactMap { line -> (timeMs: Int64, key: String)? in
            let key = normalized(line.text)
            return key.isEmpty ? nil : (line.timeMs, key)
        }
        guard entries.contains(where: { $0.timeMs > 0 }) else { return nil }

        var occurrences: [String: Int] = [:]
        for entry in entries {
            occurrences[entry.key, default: 0] += 1
        }

        // Maximale Läufe aufeinanderfolgender Kandidatenzeilen, Länge mindestens 2.
        var runs: [(startIndex: Int, length: Int)] = []
        var index = 0
        while index < entries.count {
            guard (occurrences[entries[index].key] ?? 0) >= 2 else {
                index += 1
                continue
            }
            var end = index
            while end < entries.count, (occurrences[entries[end].key] ?? 0) >= 2 {
                end += 1
            }
            if end - index >= 2 {
                runs.append((startIndex: index, length: end - index))
            }
            index = end
        }

        // Je Laufanfang: Anzahl der Läufe, längste Zeilenfolge und erste Stelle.
        var stats: [String: (count: Int, length: Int, firstIndex: Int)] = [:]
        for run in runs {
            let key = entries[run.startIndex].key
            let current = stats[key]
            stats[key] = (
                count: (current?.count ?? 0) + 1,
                length: max(current?.length ?? 0, run.length),
                firstIndex: min(current?.firstIndex ?? run.startIndex, run.startIndex)
            )
        }

        // Meiste Vorkommen, dann längere Zeilenfolge, dann die frühere.
        guard let chorus = stats.min(by: { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
            if lhs.value.length != rhs.value.length { return lhs.value.length > rhs.value.length }
            return lhs.value.firstIndex < rhs.value.firstIndex
        }) else { return nil }

        let starts = runs
            .filter { entries[$0.startIndex].key == chorus.key }
            .map { entries[$0.startIndex].timeMs }
        return starts.filter { $0 > afterMs }.min() ?? starts.min()
    }

    /// Kleinbuchstaben, ohne Satzzeichen und Symbole (etwa „♪“), mit einfachen Leerzeichen.
    private static func normalized(_ text: String) -> String {
        let kept = text.lowercased().filter { !($0.isPunctuation || $0.isSymbol) }
        return kept.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
