import SwiftUI

/// „Was ist neu“: die wichtigsten Neuerungen dieser Version in Alltagssprache.
/// Bewusst eine Seite in den Einstellungen und kein Fenster beim Start, damit
/// nichts über der Musik aufspringt.
struct WhatsNewView: View {
    private struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    private let items: [Item] = [
        .init(symbol: "sparkles", title: "More life in the app",
              detail: "Cards give way when you press them, the home page glows in the colour of the playing cover and search results glide in."),
        .init(symbol: "folder", title: "Playlist folders",
              detail: "Sort your playlists into folders on this device."),
        .init(symbol: "repeat", title: "A-B loop",
              detail: "Repeat a part of a song to practise, from the player's menu."),
        .init(symbol: "music.note.list", title: "Chorus marks",
              detail: "Dots on the progress bar show where the chorus repeats."),
        .init(symbol: "moon", title: "Focus filter",
              detail: "A calm home page while a Focus is on."),
        .init(symbol: "person.crop.circle.badge.questionmark", title: "Your listening type",
              detail: "Listening Stats shows whether you are a night owl, explorer or loyal soul, plus this year against last year."),
        .init(symbol: "film", title: "Replay as a video",
              detail: "Share your Replay as a short video for stories."),
        .init(symbol: "target", title: "Daily goal and milestones",
              detail: "A ring for today's listening goal, badges for milestones and a recap of the last seven days."),
        .init(symbol: "forward.end", title: "Often skipped",
              detail: "See which songs you keep skipping."),
        .init(symbol: "square.grid.2x2", title: "New widgets",
              detail: "Your top 3 of the week, Lock Screen widgets and a Control Center button for your top songs."),
        .init(symbol: "hand.tap", title: "Double-tap to like",
              detail: "Double-tap the cover in the player to like the song."),
        .init(symbol: "photo.on.rectangle.angled", title: "Correct covers",
              detail: "Songs no longer show another song's cover after an automatic transition. Wrong covers of downloads can be reloaded in Settings."),
        .init(symbol: "eye.slash", title: "Private Listening",
              detail: "Pause statistics, history and scrobbling for six hours."),
        .init(symbol: "magnifyingglass", title: "Siri and Spotlight",
              detail: "Ask Siri to play your top songs, and find your favourite songs in Spotlight."),
    ]

    var body: some View {
        List {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(RedPalette.accent)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("What's New")
    }
}
