import AppIntents
import Foundation
import RedBitShared

// MARK: - The app's objects, for code that has no scene

/// The objects an App Intent needs and the app's scene also owns.
///
/// Siri, Shortcuts and Spotlight perform an intent in the app's process but
/// outside the SwiftUI environment: there is no `@Environment(PlaybackController.self)`
/// to read and no `AppModel` to navigate with. They are created here, once, and
/// the `App` scene takes its `@State` values from the same holder — so there is
/// still exactly one of each. That matters for the player in particular: a second
/// `PlaybackController` boots a second output stream and fights the first for the
/// system's media slot, which is why `partySync` is not constructed inline either.
///
/// A `static let` exists as soon as anything asks for it, which covers an intent
/// performed during launch, before the first window has been made.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let controller = PlaybackController()
    let appModel = AppModel()
    let auth = AuthController()

    private init() {}

    /// Wait for the app to finish coming up before an intent touches the network
    /// or the engine.
    ///
    /// The launch task installs the cipher and PoToken wiring that a stream
    /// resolution depends on, and the app reports itself ready when the first
    /// content lands (or after its own two-second fallback). An app that is
    /// already running — the usual case for "play" and "like" — returns at once.
    func waitUntilReady() async {
        await LaunchReadiness.shared.waitForContent()
    }
}

// MARK: - What an intent may say

/// The ways a RedBit intent can fail, in words Siri can say.
///
/// `LocalizedError` rather than a bare error carrying a message: Shortcuts speaks
/// the error's `localizedDescription`, and an ordinary struct reads "The operation
/// couldn't be completed. (RedBitIntentError error 1.)" — the same trap the
/// session-expiry matcher hit in I10a-1.
enum RedBitIntentError: LocalizedError {
    case emptyQuery
    case nothingPlaying
    case signedOut
    case noResults(String)
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            "What should RED Bit look for?"
        case .nothingPlaying:
            "Nothing is playing in RED Bit."
        case .signedOut:
            "Sign in to RED Bit to like songs."
        case .noResults(let query):
            "RED Bit couldn't find a song for “\(query)”."
        case .refused(let message):
            message
        }
    }
}

// MARK: - A song, for Siri and Shortcuts

/// A song as Siri and Shortcuts see it.
///
/// The identifier is the whole entity rather than the video id, because a resolved
/// entity has to survive being saved in a shortcut and resolved again in a later
/// process. The query keeps no cache to look a bare id up in, so a title known
/// when the shortcut was made would otherwise be lost — and a queue row showing an
/// opaque id is worse than no shortcut at all.
struct SongEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Song"
    static var defaultQuery = SongQuery()

    var videoId: String
    var title: String
    var artist: String

    var id: String {
        let parts = [videoId, title, artist]
        guard let data = try? JSONEncoder().encode(parts),
              let encoded = String(data: data, encoding: .utf8) else { return videoId }
        return encoded
    }

    var displayRepresentation: DisplayRepresentation {
        artist.isEmpty
            ? DisplayRepresentation(title: "\(title)")
            : DisplayRepresentation(title: "\(title)", subtitle: "\(artist)")
    }

    init(videoId: String, title: String, artist: String) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
    }

    /// Rebuilds an entity from one of its identifiers. Nil for anything that is
    /// not one, so a shortcut saved against another app cannot be misread.
    init?(id: String) {
        guard let data = id.data(using: .utf8),
              let parts = try? JSONDecoder().decode([String].self, from: data),
              parts.count == 3, !parts[0].isEmpty else { return nil }
        self.init(videoId: parts[0], title: parts[1], artist: parts[2])
    }
}

/// How Siri and Shortcuts find a song: the app's own search, and nothing more.
///
/// Deliberately cheap — no stream resolution, no player access — because the
/// system may run this while somebody is still typing, to offer completions.
struct SongQuery: EntityStringQuery {
    func entities(for identifiers: [SongEntity.ID]) async throws -> [SongEntity] {
        identifiers.compactMap { SongEntity(id: $0) }
    }

    func entities(matching string: String) async throws -> [SongEntity] {
        let term = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let hits = try await InnertubeSearch.shared.search(term, scope: "songs")
        var seen = Set<String>()
        return hits
            .filter { $0.isTrack && !$0.id.isEmpty && seen.insert($0.id).inserted }
            .prefix(10)
            .map { SongEntity(videoId: $0.id, title: $0.title, artist: $0.resolvedArtist) }
    }

    /// What Siri matches a spoken title against.
    ///
    /// An App Shortcut's phrase parameter is matched against the values the app
    /// *suggests*, not against free text — an empty list leaves Siri asking
    /// "Which song?" no matter what was said. These are the rows already on disk
    /// (the last queue, i.e. the most recent plays), so the call stays free of
    /// network and is cheap enough for the system to run while somebody types.
    func suggestedEntities() async throws -> [SongEntity] {
        await CachedSongs.suggestions()
    }
}

/// The songs this device can name without asking the network.
///
/// The last queue is the only cached list that carries both a catalogue id and a
/// title: a downloaded track is a file with no id, and a liked id carries no
/// title. That makes it the honest half of "recent plays plus the library" —
/// the other half would be a network fetch, which this call must not do.
@MainActor
private enum CachedSongs {
    private static let limit = 50

    static func suggestions() -> [SongEntity] {
        var seen = Set<String>()
        var songs: [SongEntity] = []
        for entry in LastPlayed.load()?.tracks ?? [] {
            guard let videoId = entry.videoId,
                  !videoId.isEmpty,
                  !entry.title.isEmpty,
                  seen.insert(videoId).inserted else { continue }
            songs.append(SongEntity(videoId: videoId, title: entry.title, artist: entry.artist))
            if songs.count == limit { break }
        }
        return songs
    }
}

// MARK: - The verbs

/// What the intents do, on the main actor because the player and the navigation
/// model live there.
///
/// Kept apart from the intents themselves so an intent stays what Siri needs: a
/// title, a parameter and the sentence to say back.
@MainActor
enum AppIntentActions {
    private static func requireConsent(_ scope: RedBitLocalAutomationConsent.Scope) throws {
        guard RedBitLocalAutomationConsent.allows(scope) else {
            throw RedBitIntentError.refused(
                String(localized: "Local RED Bit automation is not authorized. Review permissions in Settings.")
            )
        }
    }

    /// Status ohne Musiktitel, Konto, URLs oder private Fehlertexte.
    /// Liest nur das vorhandene Controller-Modell, kein Netzwerkzugriff.
    static func playbackStatus() throws -> String {
        try requireConsent(.status)
        return try statusSnapshot(AppServices.shared.controller).json()
    }

    private static func statusSnapshot(_ controller: PlaybackController) -> RedBitAutomationStatus {
        let state: RedBitAutomationStatus.State
        switch controller.state {
        case .stopped: state = .stopped
        case .buffering: state = .buffering
        case .playing: state = .playing
        case .paused: state = .paused
        }
        return RedBitAutomationStatus(
            state: state, hasTrack: controller.current != nil,
            position: controller.position, duration: controller.duration,
            canNext: controller.canPlayNext, canPrevious: controller.canPlayPrevious,
            controlsLocked: PartyStore.shared.state.controlsLocked,
            hasPlaybackError: controller.lastError != nil
        )
    }

    /// Prüfung und Auftrag erfolgen auf demselben MainActor ohne Suspension.
    /// Die Quittung bestätigt nur die Anforderung, nicht hörbare Wiedergabe.
    static func transport(_ command: RedBitTransportCommand) throws -> String {
        try requireConsent(.transport)
        let controller = AppServices.shared.controller
        let decision = command.decision(for: statusSnapshot(controller))
        if decision == .requested {
            switch command {
            case .play:
                controller.togglePlayPause()
            case .pause:
                if controller.isBuffering {
                    controller.togglePlayPause()
                } else {
                    // Kein Toggle: bei einer defekten Quelle könnte ein
                    // Toggle sonst einen neuen Load statt Pause anstossen.
                    controller.noteLocalIntent()
                    controller.pausePlayback()
                }
            case .next:
                controller.next()
            case .previous:
                controller.previous()
            }
        } else if decision == .unchanged && command == .pause {
            // Auch ein bereits pausierter Nutzer kann eine ausstehende
            // automatische Fortsetzung nach einem Anruf ablehnen.
            controller.wasInterrupted = false
        }
        return try RedBitTransportCommand.Receipt(
            command: command, decision: decision, status: statusSnapshot(controller)
        ).json()
    }

    /// Eingaben und aktuelle Wiedergabegeneration werden synchron geprüft.
    /// Die Quittung enthält keinen ungeprüften Parameter und keine Musikdaten.
    static func adjust(_ adjustment: RedBitAdjustment) throws -> String {
        switch adjustment {
        case .seekSeconds, .volumePercent: try requireConsent(.transport)
        case .automix: try requireConsent(.preferences)
        }
        let controller = AppServices.shared.controller
        let decision = adjustment.decision(
            status: statusSnapshot(controller), volume: controller.volume,
            duration: controller.duration,
            loaded: controller.engineLoadedId != nil && controller.engineLoadedId == controller.current?.id,
            mixing: controller.smartMixInProgress, automixEnabled: controller.automixEnabled
        )
        if decision == .requested {
            switch adjustment {
            case .volumePercent(let percent):
                controller.volume = percent / 100
            case .seekSeconds(let seconds):
                controller.seek(to: seconds)
            case .automix(let enabled):
                controller.setAutomixEnabled(enabled)
            }
        }
        return try RedBitAdjustment.Receipt(
            adjustment: adjustment, decision: decision, status: statusSnapshot(controller),
            volume: controller.volume, automixEnabled: controller.automixEnabled
        ).json()
    }

    static func queueSummary() throws -> String {
        try requireConsent(.status)
        let controller = AppServices.shared.controller
        let start = controller.current == nil ? 0 : min(controller.queue.count, max(0, controller.playingIndex + 1))
        let upcoming = controller.queue.dropFirst(start)
        return try RedBitQueueSummary(
            total: controller.queue.count, upcoming: upcoming.count,
            automaticUpcoming: upcoming.filter(\.fromAutoplay).count,
            shuffleEnabled: controller.shuffleEnabled,
            controlsLocked: PartyStore.shared.state.controlsLocked
        ).json()
    }

    static func setPreference(_ preference: RedBitAutomationPreference) throws -> String {
        try requireConsent(.preferences)
        let controller = AppServices.shared.controller
        let settings = PlatformSettings.shared
        let eqKey = "equalizer_enabled"
        let wifiKey = "audio_quality_wifi"
        let cellKey = "audio_quality_cellular"
        let decision = preference.decision(
            locked: PartyStore.shared.state.controlsLocked, mixing: controller.smartMixInProgress,
            equalizer: settings.getBoolean(key: eqKey, default: false),
            wifiQuality: settings.getString(key: wifiKey, default: "LOSSLESS"),
            cellularQuality: settings.getString(key: cellKey, default: "LOSSLESS"),
            shuffle: controller.shuffleEnabled
        )
        if decision == .requested {
            switch preference {
            case .equalizer(let enabled):
                settings.putBoolean(key: eqKey, value: enabled)
                controller.applyEqualizer()
            case .streamQuality(let value, let metered):
                // Nur die gewählte Vorgabe ändern; keinen laufenden Titel neu laden.
                if metered { AppSettings.shared.setAudioQualityCellular(value: value) }
                else { AppSettings.shared.setAudioQualityWifi(value: value) }
                controller.refreshUpcomingURLPrefetch()
            case .shuffle(let enabled):
                if controller.shuffleEnabled != enabled { controller.toggleShuffle() }
            }
            NotificationCenter.default.post(name: .redBitAutomationPreferencesChanged, object: nil)
        }
        return try RedBitAutomationPreference.Receipt(
            preference: preference, decision: decision,
            equalizer: settings.getBoolean(key: eqKey, default: false),
            wifiQuality: settings.getString(key: wifiKey, default: "LOSSLESS"),
            cellularQuality: settings.getString(key: cellKey, default: "LOSSLESS"),
            shuffle: controller.shuffleEnabled
        ).json()
    }

    /// Einheitlicher lokaler Aufrufweg. Die Freigabe wird vor der
    /// Argumentauswertung und nochmals im jeweiligen Controller-Pfad geprüft.
    static func invokeTool(name: String, arguments: String) throws -> String {
        guard let tool = RedBitToolContract.Tool(rawValue: name) else {
            throw RedBitIntentError.refused(String(localized: "Unknown RED Bit automation tool."))
        }
        try requireConsent(tool.scope)
        let invocation: RedBitToolContract.Invocation
        do { invocation = try RedBitToolContract.parse(tool: tool, arguments: arguments) }
        catch { throw RedBitIntentError.refused(String(localized: "Invalid RED Bit automation arguments.")) }
        switch invocation {
        case .status: return try playbackStatus()
        case .queue: return try queueSummary()
        case .transport(let command): return try transport(command)
        case .adjustment(let adjustment): return try adjust(adjustment)
        case .preference(let preference): return try setPreference(preference)
        }
    }

    /// Play or pause, and say which happened.
    static func togglePlayback() async throws -> String {
        let controller = AppServices.shared.controller
        guard let current = controller.current else { throw RedBitIntentError.nothingPlaying }
        // The state is read *before* the toggle: `togglePlayPause` starts (or
        // keeps) an asynchronous load, so what it leaves behind is not always the
        // outcome this call asked for, and reading it after named the wrong one.
        let wasPlaying = controller.isPlaying || controller.isBuffering
        controller.togglePlayPause()
        return wasPlaying ? "Paused \(current.title)" : "Playing \(current.title)"
    }

    /// Play the song Siri resolved, with the search page it came from as the
    /// queue.
    ///
    /// The entity is one row and a queue is a whole answer, so the page is asked
    /// for again here rather than carried through the query. The page is only
    /// used when it still contains the picked track — a remix title or an artist
    /// spelled differently must play the track the listener picked, not the first
    /// row that came back instead.
    static func play(song: SongEntity) async throws -> String {
        await AppServices.shared.waitUntilReady()
        let controller = AppServices.shared.controller
        let entries = (try? await tracks(matching: "\(song.title) \(song.artist)")) ?? []
        if let start = entries.firstIndex(where: { $0.id == song.videoId }) {
            controller.play(entries, at: start, context: "Siri")
        } else {
            let entry = QueueEntry.youtube(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist
            )
            controller.play([entry], at: 0, context: "Siri")
        }
        return song.title
    }

    /// Open Search with the term already in the field — the same request shape a
    /// `bbtbit://search` link makes, so both roads end in the same place.
    static func search(query: String) throws -> String {
        let term = try cleaned(query)
        let appModel = AppServices.shared.appModel
        appModel.pendingSearchQuery = term
        appModel.requestedTab = .search
        appModel.focusSearch = true
        return term
    }

    /// Like or unlike what is playing.
    static func likeCurrent() async throws -> String {
        let services = AppServices.shared
        guard services.auth.signedIn else { throw RedBitIntentError.signedOut }
        guard let current = services.controller.current, let videoId = current.videoId else {
            throw RedBitIntentError.nothingPlaying
        }
        if let failure = await services.controller.toggleLikeAndWait(videoId: videoId) {
            throw RedBitIntentError.refused(failure)
        }
        return services.controller.isLiked
            ? "Liked \(current.title)"
            : "Removed \(current.title) from Liked Music"
    }

    /// Add the resolved song to the end of the queue without disturbing what is
    /// playing. With an idle player this also starts it, which is what an empty
    /// queue under "add to queue" has to mean.
    static func addToQueue(song: SongEntity) async throws -> String {
        await AppServices.shared.waitUntilReady()
        let entry = QueueEntry.youtube(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist
        )
        AppServices.shared.controller.addToQueue(entry)
        return song.title
    }

    /// The playable rows for a term, deduped and capped at a queue's worth.
    ///
    /// A search page lists the same recording twice often enough — the promoted
    /// top result and the row below it — and a queue holding one song twice is a
    /// Next that appears to do nothing.
    private static func tracks(matching term: String) async throws -> [QueueEntry] {
        let hits = try await InnertubeSearch.shared.search(term, scope: "songs")
        var seen = Set<String>()
        return hits
            .filter { $0.isTrack && !$0.id.isEmpty && seen.insert($0.id).inserted }
            .prefix(10)
            .map { $0.asEntry() }
    }

    private static func cleaned(_ query: String) throws -> String {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw RedBitIntentError.emptyQuery }
        return term
    }
}

// MARK: - The intents

/// Lokale, explizite Abfrage über Kurzbefehle. Kein Listener, keine
/// automatische Freigabe an RED ID, MCP, Siri-Drittanbieter oder Server.
struct ReadPlaybackStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Read RED Bit Playback Status"
    static var description = IntentDescription("Read limited playback status as JSON without song or account details.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = try await AppIntentActions.playbackStatus()
        return .result(value: result)
    }
}

struct ResumeRedBitIntent: AppIntent {
    static var title: LocalizedStringResource = "Resume RED Bit"
    static var description = IntentDescription("Resume the selected track without toggling active playback.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.transport(.play))
    }
}

struct PauseRedBitIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause RED Bit"
    static var description = IntentDescription("Pause playback without starting a new track.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.transport(.pause))
    }
}

struct NextRedBitIntent: AppIntent {
    static var title: LocalizedStringResource = "Next RED Bit Track"
    static var description = IntentDescription("Request the next available queue entry.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.transport(.next))
    }
}

struct PreviousRedBitIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous RED Bit Track"
    static var description = IntentDescription("Use the normal previous-track action in RED Bit.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.transport(.previous))
    }
}

struct SetRedBitVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RED Bit Volume"
    static var description = IntentDescription("Set the app volume to a value from 0 to 100 percent.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Volume (%)")
    var percent: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Set RED Bit Volume: \(\.$percent)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.adjust(.volumePercent(percent)))
    }
}

struct SeekRedBitIntent: AppIntent {
    static var title: LocalizedStringResource = "Seek in RED Bit"
    static var description = IntentDescription("Request a position in seconds within the loaded track.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Position (seconds)")
    var seconds: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Seek in RED Bit: \(\.$seconds)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.adjust(.seekSeconds(seconds)))
    }
}

struct SetRedBitAutomixIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RED Bit Automix"
    static var description = IntentDescription("Enable or disable Automix explicitly.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Automix enabled")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set RED Bit Automix: \(\.$enabled)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.adjust(.automix(enabled)))
    }
}

struct ReadRedBitQueueIntent: AppIntent {
    static var title: LocalizedStringResource = "Read RED Bit Queue Summary"
    static var description = IntentDescription("Read queue counts without song details.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.queueSummary())
    }
}

struct SetRedBitEqualizerIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RED Bit Equalizer"
    static var description = IntentDescription("Enable or disable the saved equalizer setting.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Equalizer enabled")
    var enabled: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.setPreference(.equalizer(enabled)))
    }
}

struct SetRedBitStreamQualityIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RED Bit Streaming Quality"
    static var description = IntentDescription("Set LOW, MEDIUM, HIGH or LOSSLESS for the selected network.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Streaming quality")
    var quality: String

    @Parameter(title: "Mobile data")
    var metered: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.setPreference(.streamQuality(quality, metered: metered)))
    }
}

struct SetRedBitShuffleIntent: AppIntent {
    static var title: LocalizedStringResource = "Set RED Bit Shuffle"
    static var description = IntentDescription("Enable or disable shuffle without toggling it twice.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Shuffle enabled")
    var enabled: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.setPreference(.shuffle(enabled)))
    }
}

/// Lokale JSON-Brücke für alle zwölf Operationen, kein Remote-Endpunkt.
struct InvokeRedBitToolIntent: AppIntent {
    static var title: LocalizedStringResource = "Invoke RED Bit Tool"
    static var description = IntentDescription("Call a documented local RED Bit tool with JSON arguments.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Tool name")
    var tool: String

    @Parameter(title: "JSON arguments")
    var arguments: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppIntentActions.invokeTool(name: tool, arguments: arguments))
    }
}

/// Play or pause what is already loaded. Background-capable: a listener who says
/// "pause" is not asking for a window.
struct PlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause"
    static var description = IntentDescription("Play or pause what RED Bit is playing.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let line = try await AppIntentActions.togglePlayback()
        return .result(dialog: "\(line)")
    }
}

/// Play a song by name. The app opens because the match is a guess — the player
/// and the queue are where a listener checks it — and because a cold launch's
/// stream wiring settles behind the first window.
struct PlaySongIntent: AppIntent {
    static var title: LocalizedStringResource = "Play a Song"
    static var description = IntentDescription("Search RED Bit for a song and start playing it.")
    static var openAppWhenRun = true

    @Parameter(title: "Song", requestValueDialog: "Which song?")
    var song: SongEntity

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$song)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await AppIntentActions.play(song: song)
        return .result(dialog: "Playing \(title) in RED Bit")
    }
}

/// Open Search with a term. The one intent that must open the app: its whole
/// result is the screen.
struct SearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Search"
    static var description = IntentDescription("Open RED Bit's search with a query.")
    static var openAppWhenRun = true

    @Parameter(title: "Search For", requestValueDialog: "What should RED Bit search for?")
    var query: String

    init() {}

    init(query: String) {
        self.query = query
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Search for \(\.$query)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let term = try await AppIntentActions.search(query: query)
        return .result(dialog: "Searching RED Bit for \(term)")
    }
}

/// Like or unlike the current track. Background-capable for the same reason as
/// pause — and because liking needs something playing, which means this app is
/// already alive in the audio session.
struct LikeCurrentSongIntent: AppIntent {
    static var title: LocalizedStringResource = "Like the Current Song"
    static var description = IntentDescription("Like or unlike what is playing in RED Bit.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let line = try await AppIntentActions.likeCurrent()
        return .result(dialog: "\(line)")
    }
}

/// Add a song by name to the end of the queue.
struct AddToQueueIntent: AppIntent {
    static var title: LocalizedStringResource = "Add to the Queue"
    static var description = IntentDescription("Find a song and add it to the end of RED Bit's queue.")
    static var openAppWhenRun = true

    @Parameter(title: "Song", requestValueDialog: "Which song?")
    var song: SongEntity

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$song) to the queue")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await AppIntentActions.addToQueue(song: song)
        return .result(dialog: "Added \(title) to the queue")
    }
}

/// Eine eigene Playlist, wie Kurzbefehle sie zur Auswahl anbieten.
struct PlaylistEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist"
    static var defaultQuery = PlaylistQuery()

    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

/// Die eigenen, bearbeitbaren Playlists des angemeldeten Kontos.
struct PlaylistQuery: EntityStringQuery {
    func entities(for identifiers: [PlaylistEntity.ID]) async throws -> [PlaylistEntity] {
        let wanted = Set(identifiers)
        return try await suggestedEntities().filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [PlaylistEntity] {
        let term = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = try await suggestedEntities()
        guard !term.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    func suggestedEntities() async throws -> [PlaylistEntity] {
        await LibraryActions.userPlaylists().map { PlaylistEntity(id: $0.playlistId, title: $0.title) }
    }
}

/// Fügt den laufenden Song einer eigenen Playlist hinzu.
struct AddCurrentSongToPlaylistIntent: AppIntent {
    static var title: LocalizedStringResource = "Add the Current Song to a Playlist"
    static var description = IntentDescription("Add what is playing in RED Bit to one of your playlists.")
    static var openAppWhenRun = false

    @Parameter(title: "Playlist", requestValueDialog: "Which playlist?")
    var playlist: PlaylistEntity

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Add the current song to \(\.$playlist)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await AppServices.shared.waitUntilReady()
        let services = AppServices.shared
        guard services.auth.signedIn else { throw RedBitIntentError.signedOut }
        guard let current = services.controller.current, let videoId = current.videoId else {
            throw RedBitIntentError.nothingPlaying
        }
        if let failure = await LibraryActions.addToPlaylist(playlistId: playlist.id, videoId: videoId) {
            throw RedBitIntentError.refused(failure)
        }
        return .result(dialog: "Added \(current.title) to \(playlist.title)")
    }
}

/// Spielt die eigenen meistgehörten Songs gemischt, aus den Hördaten auf dem
/// Gerät. Kein Netz für die Auswahl; nur die Wiedergabe selbst lädt.
struct PlayTopSongsIntent: AppIntent {
    static var title: LocalizedStringResource = "Play My Top Songs"
    static var description = IntentDescription("Shuffle the songs you listen to most in RED Bit.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await AppServices.shared.waitUntilReady()
        let songs = ListeningInsights.load().songs.prefix(30)
        guard !songs.isEmpty else { throw RedBitIntentError.refused(String(localized: "Play a few songs first, then RED Bit knows your favourites.")) }
        let entries = songs.shuffled().map { song in
            QueueEntry.youtube(
                videoId: song.id, title: song.title, artist: song.artist,
                thumbnailUrl: song.art, albumName: song.album,
                artistId: song.artistId, albumId: song.albumId
            )
        }
        AppServices.shared.controller.play(entries, at: 0, context: "Siri")
        return .result(dialog: "Playing your top songs in RED Bit")
    }
}

/// Öffnet die Hörstatistik (den Rückblick) – derselbe Weg wie das Widget.
struct OpenListeningStatsIntent: AppIntent {
    static var title: LocalizedStringResource = "Show My Listening Stats"
    static var description = IntentDescription("Open your Replay and listening stats in RED Bit.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppServices.shared.appModel.replayPresented = true
        return .result()
    }
}

// MARK: - Siri and Spotlight phrases

/// The phrases Siri answers to, and the entry points Spotlight lists.
///
/// Shortcuts does not need this: every intent above is already a Shortcuts action
/// by existing. These phrases are what make them reachable by voice and from a
/// Spotlight search for the app.
struct RedBitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlaySongIntent(),
            phrases: [
                "Play \(\.$song) in \(.applicationName)",
                "Play \(\.$song) on \(.applicationName)"
            ],
            shortTitle: "Play a Song",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: PlayPauseIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Play or pause \(.applicationName)"
            ],
            shortTitle: "Play or Pause",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: SearchIntent(),
            phrases: ["Search in \(.applicationName)"],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: LikeCurrentSongIntent(),
            phrases: ["Like this song in \(.applicationName)"],
            shortTitle: "Like This Song",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: AddToQueueIntent(),
            phrases: ["Add \(\.$song) to the queue in \(.applicationName)"],
            shortTitle: "Add to Queue",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: AddCurrentSongToPlaylistIntent(),
            phrases: ["Add this song to a playlist in \(.applicationName)"],
            shortTitle: "Add to Playlist",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: PlayTopSongsIntent(),
            phrases: ["Play my top songs in \(.applicationName)"],
            shortTitle: "My Top Songs",
            systemImageName: "star.fill"
        )
        AppShortcut(
            intent: OpenListeningStatsIntent(),
            phrases: ["Show my listening stats in \(.applicationName)"],
            shortTitle: "Listening Stats",
            systemImageName: "chart.bar.fill"
        )
    }
}

/// Ask the system to re-read what Siri may match against.
///
/// The suggestion list is resolved when a shortcut runs, and the system caches it
/// until the app says otherwise. Throttled: a track change is not worth a
/// parameter update each time, and what the list says changes only as the queue
/// does.
@MainActor
enum AppShortcutRefresh {
    private static var lastUpdate = Date.distantPast
    private static let interval: TimeInterval = 300

    static func schedule() {
        let now = Date()
        guard now.timeIntervalSince(lastUpdate) >= interval else { return }
        lastUpdate = now
        RedBitShortcuts.updateAppShortcutParameters()
    }
}

/// Fokus-Filter: In einem Fokus (etwa „Arbeit“) wird die Startseite ruhig.
/// Erinnerungen, neue Veröffentlichungen und Videos verschwinden, die Mixe
/// bleiben bei Vertrautem. Endet der Fokus, ruft das System den Filter ohne
/// Wert auf, und die Startseite ist wieder wie eingestellt.
struct RedBitFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Calm Home"
    static var description: IntentDescription? = IntentDescription(
        "Keeps Home quiet during this Focus: familiar mixes only, no memories, new releases or videos."
    )

    @Parameter(title: "Calm Home")
    var calmHome: Bool?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: (calmHome ?? false) ? "Calm Home" : "Normal Home")
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(calmHome ?? false, forKey: HomeMemories.focusCalmKey)
        return .result()
    }
}
