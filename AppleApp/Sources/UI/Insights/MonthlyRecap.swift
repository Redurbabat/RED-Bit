import SwiftUI
import UserNotifications

/// Monatsrückblick als lokale Mitteilung am 1. jedes Monats um 10 Uhr.
///
/// Beim Wechsel in den Hintergrund wird die Mitteilung für den nächsten
/// Monatsersten neu geplant, mit den Zahlen des laufenden Monats: Minuten,
/// Top-Song, neue Künstler. Sie kommt also mit dem Stand des letzten Hörens im
/// Monat. Kein Server, keine Daten verlassen das Gerät. Ab Werk aus; die
/// Erlaubnis wird erst beim Einschalten erfragt.
@MainActor
enum MonthlyRecap {
    static let enabledKey = "redbit.recap.monthly"
    private static let identifier = "redbit.recap.next"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Schaltet den Rückblick ein (mit Erlaubnisabfrage) oder aus. Liefert, ob er
    /// jetzt an ist.
    static func setEnabled(_ on: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard on else {
            UserDefaults.standard.set(false, forKey: enabledKey)
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return false
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        UserDefaults.standard.set(granted, forKey: enabledKey)
        if granted { reschedule() }
        return granted
    }

    /// Plant die Mitteilung für den nächsten Monatsersten mit den aktuellen
    /// Zahlen neu. Ohne Hördaten im laufenden Monat wird nichts geplant.
    static func reschedule(now: Date = Date()) {
        guard isEnabled else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let insights = ListeningInsights.load(now: now)
        let key = ListeningStore.monthKey(now)
        guard let month = insights.months.first(where: { $0.key == key }), month.minutes >= 10 else { return }

        let monthName = month.date.formatted(.dateTime.month(.wide))
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your \(monthName) in RED Bit")
        var lines: [String] = [String(localized: "\(Int(month.minutes.rounded())) minutes of music")]
        if let top = month.top {
            lines.append(String(localized: "Top song: \(top.title) – \(top.artist)"))
        }
        if !month.newArtists.isEmpty {
            lines.append(String(localized: "\(month.newArtists.count) new artists"))
        }
        content.body = lines.joined(separator: " · ")
        content.sound = .default

        var components = DateComponents()
        components.day = 1
        components.hour = 10
        components.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

/// Schalter in den Einstellungen unter „Deine Daten & Sicherung“.
struct MonthlyRecapRow: View {
    @State private var enabled = MonthlyRecap.isEnabled
    @State private var denied = false

    var body: some View {
        Toggle(isOn: Binding(
            get: { enabled },
            set: { wanted in
                Task {
                    let now = await MonthlyRecap.setEnabled(wanted)
                    enabled = now
                    denied = wanted && !now
                }
            }
        )) {
            SettingsLine(
                glyph: .replay,
                title: "Monthly Recap",
                subtitle: denied
                    ? "Notifications are off for RED Bit. Turn them on in the Settings app."
                    : "On the 1st of each month: your minutes, top song and new artists."
            ) {
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }
}
