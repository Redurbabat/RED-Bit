import SwiftUI
import WidgetKit

/// Gemeinsamer Schlüssel mit dem Widget (App Group).
enum AppAccentWidgetSync {
    static let groupKey = "red.appAccentRGB"

    static func publish(_ accent: AppAccent) {
        guard let defaults = UserDefaults(suiteName: "group.com.babat.bbtbit") else { return }
        if let c = accent.rgb {
            defaults.set([c.0, c.1, c.2], forKey: groupKey)
        } else {
            defaults.removeObject(forKey: groupKey)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Liest im Modus „Aus dem Cover“ die Farbe des laufenden Songs.
struct AppAccentCoverTracker: ViewModifier {
    @AppStorage(AppAccent.storageKey) private var raw = AppAccent.system.rawValue
    @Environment(PlaybackController.self) private var controller

    func body(content: Content) -> some View {
        content
        // Nur hier, einmal pro Fenster-Wurzel: Widget bekommt die feste Farbe.
        .onChange(of: raw, initial: true) { _, value in
            AppAccentWidgetSync.publish(AppAccent(rawValue: value) ?? .system)
        }
        .task(id: TrackKey(mode: raw, id: controller.current?.id)) {
            guard raw == AppAccent.cover.rawValue, let entry = controller.current else {
                AppAccentStore.shared.coverColor = nil
                return
            }
            let accent = await ArtworkPalette.accent(
                data: entry.artworkData, url: entry.thumbnailUrl, seed: entry.id.hashValue)
            guard !Task.isCancelled else { return }
            AppAccentStore.shared.coverColor = accent
        }
    }

    private struct TrackKey: Equatable {
        let mode: String
        let id: String?
    }
}
