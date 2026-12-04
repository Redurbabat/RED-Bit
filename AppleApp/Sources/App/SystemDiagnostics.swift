import Foundation
import MetricKit

/// Sammelt Absturz-, Hänger- und Energieberichte des Systems (MetricKit) lokal.
///
/// Das System liefert diese Berichte höchstens einmal am Tag, meist beim
/// nächsten Start nach dem Ereignis. Sie bleiben auf dem Gerät, bis jemand sie
/// in der Musik-Diagnose teilt. Gespeichert werden höchstens die letzten
/// `limit` Berichte; ältere werden gelöscht.
final class SystemDiagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = SystemDiagnostics()
    static let limit = 12

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RedBit/SystemDiagnostics", isDirectory: true)
    }

    private var started = false

    /// Meldet sich einmal bei MetricKit an. Weitere Aufrufe tun nichts.
    func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
        // Berichte, die vor dieser Anmeldung zugestellt wurden.
        let pending = MXMetricManager.shared.pastDiagnosticPayloads
        if !pending.isEmpty { didReceive(pending) }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            Self.store(payload.jsonRepresentation(), date: payload.timeStampEnd)
        }
    }

    static func store(_ json: Data, date: Date) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(date.timeIntervalSince1970)
        try? json.write(to: folder.appendingPathComponent("diagnose-\(stamp)-\(UUID().uuidString.prefix(8)).json"), options: .atomic)
        let saved = savedReports()
        if saved.count > limit {
            saved.dropLast(limit).forEach { try? files.removeItem(at: $0) }
        }
    }

    /// Gespeicherte Berichte, älteste zuerst.
    static func savedReports() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Alle gespeicherten Berichte als eine JSON-Liste zum Teilen.
    static func combinedReport() throws -> URL {
        let parts = savedReports().compactMap { try? Data(contentsOf: $0) }
        var combined = Data("[".utf8)
        combined.append(Data(parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: ",\n").utf8))
        combined.append(Data("]".utf8))
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("RED-Bit-Systemberichte.json")
        try combined.write(to: target, options: .atomic)
        return target
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }
}
