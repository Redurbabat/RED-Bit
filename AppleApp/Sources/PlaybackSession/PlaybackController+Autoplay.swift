import Foundation
import RedBitShared
import os
#if os(iOS)
import UIKit
#if DEBUG
import AVFoundation
#endif
#else
import AppKit
#endif

// Autoplay: recommendations, taste scores, Smart Sequencing and presence.
extension PlaybackController {
    /// The queue is a promise: once a recommendation is in it, it stays where
    /// it is until the listener plays, skips, moves or removes it. What the
    /// listener does — a skip, a like, a new pick — steers the *next* fill,
    /// because the next fill is seeded from whatever is playing then. It never
    /// rewrites the fill already shown.
    /// In Party-Sitzungen liefert nur der per RedBit-Regel gewählte Teilnehmer.
    private var canSupplyRecommendations: Bool {
        PartyAutoplayRules.shared.canSupply(
            party: PartyStore.shared.state, localPreference: autoplayEnabled
        )
    }

    private func autoplayRoom() -> Int {
        let party = PartyStore.shared.state
        guard party.inParty else {
            return max(0, PlaybackQueuePolicy.fillRoom(queue, after: playingIndex))
        }
        let playingID = current.flatMap { youtubeVideoID(for: $0) }
        let index = party.queue.items.firstIndex { $0.videoId == playingID }
            ?? Int(party.queue.index)
        let upcoming = party.queue.items.dropFirst(max(0, index + 1))
        return max(0, PlaybackQueuePolicy.autoplayTarget
            - upcoming.filter(\.fromAutoplay).count)
    }

    func maybeAutoplay(force: Bool = false, lowWaterRefill: Bool = false, seedOverride: String? = nil) {
        guard NetworkQuality.shared.connected, canSupplyRecommendations else { return }
        // Server-Echo abwarten, sonst könnten fünf identische Queue-Batches entstehen.
        if PartyStore.shared.inParty, !partyAutoplayPendingIDs.isEmpty { return }
        if force {
            // A forced fill tops the tail up to its target; it does not replace it.
            guard autoplayRoom() > 0 else { return }
        }
        // RedBit füllt nach jedem Titelwechsel auf zehn Empfehlungen auf,
        // nicht erst bei weniger als drei vorausliegenden Queue-Einträgen.
        let due = force || (lowWaterRefill && autoplayRoom() > 0)
        guard due else { return }
        guard let context = recommendationContext else {
            matchAutoplaySeedIfNeeded()
            if effectiveAutoplayEnabled {
                PlaybackDebugLog.shared.record(
                    "autoplay: no context (repeatAll=\(repeatMode == .all) state=\(state) youtube=\(current.flatMap { youtubeVideoID(for: $0) } != nil))",
                    about: current?.id
                )
            }
            return
        }
        if autoplayEmptyContext != context {
            autoplayEmptyContext = context
            autoplayEmptyFailures = 0
            autoplayEmptyRetryTask?.cancel()
            autoplayEmptyRetryTask = nil
        }
        guard let request = autoplayRefresh.begin(context, force: force) else { return }
        let currentVideoId = String(context.source.dropFirst(3))
        let videoId = seedOverride ?? currentVideoId
        PlaybackDebugLog.shared.record("autoplay: fill requested (force=\(force) count=\(queue.count) index=\(playingIndex))", about: current?.id)
        // Ein Video-Upload startet einen Video-Sender, solange die Option
        // „Prefer Music Only“ seine Audioversion nicht bevorzugt.
        let radioEntry = queue.last { youtubeVideoID(for: $0) == videoId } ?? current
        let videoRadio = radioEntry?.isVideo == true
            && (PartyStore.shared.inParty
                || !PlatformSettings.shared.getBoolean(key: "prefer_music_only", default: false))
        fetchRecommendations(videoId: videoId, preferVideo: videoRadio) { [weak self] json, _ in
            Task { @MainActor in
                guard let self, self.canSupplyRecommendations else { return }
                guard let json else {
                    PlaybackDebugLog.shared.record("autoplay: recommendations fetch returned nothing", about: videoId)
                    self.scheduleEmptyAutoplayRetry(request: request)
                    return
                }
                guard let currentContext = self.recommendationContext,
                      self.autoplayRefresh.accepts(request, current: currentContext) else {
                    let now = self.recommendationContext
                    let retry = self.autoplayRefresh.shouldRetry(request)
                    PlaybackDebugLog.shared.record(
                        "autoplay: fill discarded (state=\(self.state) context=\(now != nil) source=\(now?.source == context.source) index=\(now?.index == context.index) playGen=\(now?.playbackGeneration == context.playbackGeneration) queueRev=\(now?.queueEditRevision == context.queueEditRevision) session=\(now?.sessionGeneration == context.sessionGeneration)) retry=\(retry)",
                        about: videoId
                    )
                    if retry {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(2))
                            self?.maybeAutoplay(force: true)
                        }
                    }
                    return
                }
                // Fills only ever append. Anything already queued — list rows,
                // the listener's own additions, earlier recommendations — keeps
                // its place.
                let kept = self.queue
                guard kept.indices.contains(self.playingIndex) else { return }
                let room = self.autoplayRoom()
                guard room > 0 || !force else { return }
                // QueueBuilder reads the final existing entry as the station seed.
                // Its filtering snapshot ends with the current song; actual queue
                // positions and manual/list priority are unchanged.
                // Der Server-Stand ist maßgebend; die lokale Party-Queue
                // enthält nur das synchronisierte aktuelle Stück.
                let party = PartyStore.shared.state
                let serverEntries: [QueueEntry] = party.inParty ? party.queue.items.map {
                    QueueEntry.youtube(
                        videoId: $0.videoId, title: $0.title, artist: $0.artist,
                        thumbnailUrl: $0.thumbnailUrl, fromAutoplay: $0.fromAutoplay
                    )
                } : []
                let filteringEntries = (party.inParty
                    ? serverEntries.filter { $0.id != kept[self.playingIndex].id }
                    : kept.enumerated().filter { $0.offset != self.playingIndex }.map(\.element))
                    + [kept[self.playingIndex]]
                let existing = (try? JSONEncoder().encode(filteringEntries.map {
                    $0.asSongJSON(videoIDOverride: $0.id == self.current?.id ? currentVideoId : self.youtubeVideoID(for: $0))
                }))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                let extraJson = QueueBuilderBridge.shared.extendJson(
                    existingJson: existing, candidatesJson: json,
                    limit: Int32(max(0, room)), preferVideos: videoRadio
                )
                guard let data = extraJson.data(using: .utf8),
                      let songs = try? JSONDecoder().decode([SongDTO].self, from: data) else {
                    PlaybackDebugLog.shared.record("autoplay: queue builder returned unreadable JSON", about: videoId)
                    return
                }
                var known = Set(kept.map(\.id))
                if party.inParty { known.formUnion(party.queue.items.map(\.videoId)) }
                let extras = songs.filter { known.insert($0.videoId).inserted }.map {
                    QueueEntry.youtube(
                        videoId: $0.videoId, title: $0.title, artist: $0.artist,
                        thumbnailUrl: $0.thumbnailUrl, durationText: $0.durationText,
                        albumName: $0.albumName, artistId: $0.artistId, albumId: $0.albumId,
                        fromAutoplay: true, isVideo: $0.isVideo ?? false
                    )
                }
                // Original-RedBit respektiert die Reihenfolge der Radio-Antwort.
                // Nur ein ausdrücklich eingeschaltetes AutoMix kann später den
                // noch nicht abgespielten Bereich neu ordnen.
                // Ausnahme: Songs, die hier meistens übersprungen werden, fallen weg,
                // und fast immer übersprungene Künstler kommen ans Ende.
                let taste = RecommendationTasteCache.shared.current()
                let ordered = RecommendationTaste.refine(
                    extras, profile: taste, id: \.id, artist: \.artist
                )
                PlaybackDebugLog.shared.record("autoplay: \(songs.count) candidates, \(ordered.count) appended (room=\(room) tasteDropped=\(extras.count - ordered.count))", about: videoId)
                guard !ordered.isEmpty else {
                    self.scheduleEmptyAutoplayRetry(request: request)
                    return
                }
                if party.inParty {
                    self.sendPartyAutoplay(ordered, currentID: currentVideoId)
                    return
                }
                self.autoplayRefresh.noteFilled()
                self.autoplayEmptyFailures = 0
                self.autoplayEmptyRetryTask?.cancel()
                self.queue = PlaybackQueuePolicy.appendingFill(kept, extras: ordered)
                self.rememberQueuedRecommendations(ordered)
                self.persistSession()
                self.syncEngineQueueNext()
                self.scheduleSequencing()
            }
        }
    }

    /// Eine verspätete Radio-Antwort darf die lokale Wiedergabe am
    /// natürlichen Queue-Ende nicht dauerhaft beenden. Party und Repeat
    /// haben ihre eigenen Regeln; ohne gültigen Seed gibt es kein Warten.
    func beginAutoplayEndWait() -> Bool {
        guard effectiveAutoplayEnabled, repeatMode == .off,
              !PartyStore.shared.inParty, NetworkQuality.shared.connected,
              current != nil, autoplayEndWait == nil else { return false }
        let previousState = state
        state = .buffering
        guard let context = recommendationContext else {
            state = previousState
            return false
        }
        autoplayEndWait = AutoplayEndWait(context: context, now: ProcessInfo.processInfo.systemUptime)
        nowPlaying.updateRate(0, position: position)
        debugLog.record("autoplay: waiting for late recommendations at queue end", about: current?.id)
        maybeAutoplay(force: true)
        return true
    }

    func pollAutoplayEndWait() {
        guard let pending = autoplayEndWait else { return }
        let sameSelection = playGeneration == pending.context.playbackGeneration
            && playingIndex == pending.context.index
        let next = nextPlayableIndex(after: playingIndex)
        let context = repeatMode == .off && !PartyStore.shared.inParty ? recommendationContext : nil
        switch pending.decision(current: context, now: ProcessInfo.processInfo.systemUptime,
                                waiting: state == .buffering && sameSelection, hasNext: next != nil) {
        case .wait:
            return
        case .advance:
            guard let next else { return }
            autoplayEndWait = nil
            debugLog.record("autoplay: late recommendations arrived; continuing", about: current?.id)
            automaticLoadEntryId = queue[next].id
            loadCurrent(next, refreshAutoplay: false)
        case .finish:
            cancelAutoplayEndWait()
            finishNaturalQueueEnd()
        case .cancel:
            autoplayEndWait = nil
        }
    }

    func cancelAutoplayEndWait() {
        guard autoplayEndWait != nil else { return }
        autoplayEndWait = nil
        autoplayRefresh.invalidate()
        autoplayEmptyRetryTask?.cancel()
        autoplayEmptyRetryTask = nil
    }

    /// Eine leere Antwort bekommt einen kurzen Zweitversuch. Nur am echten
    /// Queue-Ende läuft der 15-Sekunden-Watchdog, und niemals nach Trackwechsel.
    private func scheduleEmptyAutoplayRetry(request: AutoplayRefreshState.Request) {
        guard let context = recommendationContext,
              autoplayRefresh.accepts(request, current: context),
              autoplayRoom() > 0 else { return }
        let party = PartyStore.shared.state
        let atEnd: Bool
        if party.inParty {
            let id = current.flatMap { youtubeVideoID(for: $0) }
            let index = party.queue.items.firstIndex { $0.videoId == id }
                ?? Int(party.queue.index)
            atEnd = index >= party.queue.items.count - 1
        } else {
            atEnd = playingIndex >= 0 && playingIndex == queue.count - 1
        }
        guard atEnd else { return }
        autoplayEmptyFailures += 1
        let failures = autoplayEmptyFailures
        let delay = AutoplayEmptyPolicy.waitSeconds(forFailureCount: failures)
        let previousIndex = AutoplayEmptyPolicy.seedIndex(
            currentIndex: playingIndex, failureCount: failures
        )
        let precedingID = queue.indices.contains(previousIndex)
            ? youtubeVideoID(for: queue[previousIndex]) : nil
        autoplayEmptyRetryTask?.cancel()
        autoplayEmptyRetryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return }
            guard let self, let latest = self.recommendationContext,
                  self.autoplayRefresh.accepts(request, current: latest) else { return }
            // Wie das Original fragt ein pausierter Player nicht weiter.
            while self.state == .paused {
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
                guard let updated = self.recommendationContext,
                      self.autoplayRefresh.accepts(request, current: updated) else { return }
            }
            self.maybeAutoplay(force: true, seedOverride: failures > 1 ? precedingID : nil)
        }
    }

    /// Anders als die lokale Wiedergabe darf eine Party-Queue niemals direkt
    /// geändert werden. Bestätigt ist eine Ergänzung erst beim Server-Echo.
    private func sendPartyAutoplay(_ entries: [QueueEntry], currentID: String) {
        let party = PartyStore.shared.state
        guard party.inParty, canSupplyRecommendations,
              current.flatMap({ youtubeVideoID(for: $0) }) == currentID,
              partyAutoplayPendingIDs.isEmpty else { return }
        let index = party.queue.items.firstIndex { $0.videoId == currentID }
            ?? Int(party.queue.index)
        let upcoming = party.queue.items.dropFirst(max(0, index + 1))
        let room = max(0, PlaybackQueuePolicy.autoplayTarget
            - upcoming.filter(\.fromAutoplay).count)
        var known = Set(party.queue.items.map(\.videoId))
        let fresh = Array(entries.filter { known.insert($0.id).inserted }.prefix(room))
        guard !fresh.isEmpty else { return }
        guard PartyCoordinator.shared.queueAdd(
            tracks: fresh.map { $0.asPartyTrack() }, playNext: false
        ) else { return }
        partyAutoplayPendingIDs = Set(fresh.map(\.id))
        partyAutoplayEchoTask?.cancel()
        partyAutoplayEchoTask = Task { @MainActor [weak self] in
            for _ in 0..<12 {
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
                guard let self else { return }
                let state = PartyStore.shared.state
                guard state.inParty,
                      self.current.flatMap({ self.youtubeVideoID(for: $0) }) == currentID else {
                    self.partyAutoplayPendingIDs = []
                    return
                }
                if !self.partyAutoplayPendingIDs.isDisjoint(
                    with: Set(state.queue.items.map(\.videoId))
                ) {
                    self.partyAutoplayPendingIDs = []
                    self.rememberQueuedRecommendations(fresh)
                    self.autoplayRefresh.noteFilled()
                    self.autoplayEmptyFailures = 0
                    self.autoplayEmptyRetryTask?.cancel()
                    return
                }
            }
            // Kein Echo ist kein Erfolg. Beim nächsten Titelwechsel ist die
            // Empfehlung wieder möglich; kein stiller lokaler Queue-Eingriff.
            self?.partyAutoplayPendingIDs = []
            self?.autoplayRefresh.invalidate()
        }
    }

    /// Erst nachdem die Queue lokal bzw. auf dem Party-Server bestätigt wurde,
    /// zählen Vorschläge für die Option „Nicht erneut empfehlen“ als angeboten.
    private func rememberQueuedRecommendations(_ entries: [QueueEntry]) {
        guard !entries.isEmpty,
              let data = try? JSONEncoder().encode(entries.map { $0.asSongJSON() }),
              let json = String(data: data, encoding: .utf8) else { return }
        QueueBuilderBridge.shared.rememberSuggestedJson(songsJson: json)
    }

    private func fetchRecommendations(videoId: String, preferVideo: Bool, response: @escaping (String?, String?) -> Void) {
        #if DEBUG
        if let recommendationFetchOverride { recommendationFetchOverride(videoId, response); return }
        #endif
        AutoPlayBridge.shared.related(videoId: videoId, preferVideo: preferVideo, callback: AutoPlayAdapter(response))
    }

    private func matchAutoplaySeedIfNeeded() {
        guard effectiveAutoplayEnabled, repeatMode != .all, state != .stopped,
              let entry = current, entry.source.hasPrefix("src:"),
              let request = autoplaySeeds.begin(entryID: entry.id, playbackGeneration: playGeneration,
                  sessionGeneration: PageSession.generation(), now: Date()),
              let data = try? JSONEncoder().encode(entry.asSongJSON()),
              let json = String(data: data, encoding: .utf8) else { return }
        AutoPlayBridge.shared.seed(songJson: json, callback: AutoPlayAdapter { [weak self] seed, _ in
            Task { @MainActor in
                guard let self else { return }
                let accepted = self.autoplaySeeds.finish(request, seed: seed, currentID: self.current?.id,
                    playbackGeneration: self.playGeneration, sessionGeneration: PageSession.generation(), now: Date())
                if accepted { self.maybeAutoplay(force: true) }
            }
        })
    }

    func tasteScores(_ entries: [QueueEntry], transitionFits: [Int: Double] = [:]) -> [Double] {
        let taste = ListeningStore.shared.summary(includeGenres: true)
        let lastPlayed = ListeningStore.shared.lastPlayedByTrack()
        let now = Date().timeIntervalSince1970 * 1000
        return entries.enumerated().map { index, entry in
            let primaryArtist = ListeningStore.primaryArtist(entry.artist) ?? entry.artist
            let artistRank = taste.artists.firstIndex {
                $0.name.caseInsensitiveCompare(primaryArtist) == .orderedSame
            }
            let artistAffinity = artistRank.map { max(0, 1.0 - Double($0) / 10.0) } ?? 0
            let artistGenres = ListeningStore.shared.knownGenres[primaryArtist] ?? []
            let genreRank = taste.genres.firstIndex { genre in
                artistGenres.contains { $0.caseInsensitiveCompare(genre.name) == .orderedSame }
            }
            let genreAffinity = genreRank.map { max(0, 1.0 - Double($0) / 10.0) } ?? 0
            return PlaybackQueuePolicy.score(
                transitionFit: transitionFits[index], affinity: max(artistAffinity, genreAffinity),
                playedAt: lastPlayed[entry.id], now: now
            )
        }
    }

    /// Re-sequence one bounded list window and settle each recommendation batch.
    func scheduleSequencing() {
        sequencingTask?.cancel()
        sequencingGeneration &+= 1
        guard automixSequencingEnabled, let current,
              PlaybackPreparationPolicy.allowsExtraAnalysis(
                active: state == .playing || state == .buffering,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
              ) else { return }
        let generation = sequencingGeneration
        let snapshot = queue
        let index = playingIndex
        let playbackGeneration = playGeneration
        let sessionGeneration = PageSession.generation()
        let currentPath = loadedSourcePath
        let fade = Double(PlatformSettings.shared.getInt(key: "crossfade_seconds", default: 0))
        let skipVocals = automixPerformanceMode == "EFFICIENT"
        let listPositions = PlaybackQueuePolicy.rollingListWindow(snapshot, after: index)
        let autoplayPositions = PlaybackQueuePolicy.autoplayIndices(snapshot, after: index).filter {
            $0 > index + PlaybackQueuePolicy.committedRows && !settledAutoplayIds.contains(snapshot[$0].id)
        }
        guard listPositions.count > 1 || autoplayPositions.count > 1 else { return }
        // Taste/freshness is the fallback and stable tie-break. Sequencing never
        // resolves a stream: it analyzes only local or completed cached files.
        let fallback = tasteScores(snapshot)
        sequencingTask = Task(priority: .utility) { [weak self] in
            var transitionFits: [Int: Double] = [:]
            var analyzedChain: [Int] = []
            var analyzedTracks = 0
            var analyzedBytes: Int64 = 0
            var skippedForBudget = 0
            let analysisByteBudget: Int64 = 512 * 1024 * 1024

            if let currentPath, FileManager.default.fileExists(atPath: currentPath), listPositions.count > 1 {
                var candidates: [(position: Int, path: String, text: String)] = []
                for position in PlaybackQueuePolicy.ranked(listPositions, scores: fallback) {
                    if Task.isCancelled || ProcessInfo.processInfo.isLowPowerModeEnabled { return }
                    let entry = snapshot[position]
                    let path: String?
                    if entry.isLocal, FileManager.default.fileExists(atPath: entry.source) {
                        path = entry.source
                    } else if entry.source.hasPrefix("yt:"), let id = entry.videoId {
                        path = await StreamFileCache.shared.path(for: id, allowGrowing: false)
                    } else {
                        path = nil
                    }
                    guard let path, FileManager.default.fileExists(atPath: path),
                          let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber else { continue }
                    let bytes = size.int64Value
                    guard bytes > 0, bytes <= analysisByteBudget - analyzedBytes else {
                        skippedForBudget += 1
                        continue
                    }
                    analyzedBytes += bytes
                    candidates.append((position, path, entry.itemText))
                }

                analyzedTracks = candidates.count
                var remaining = candidates
                var previousPath = currentPath
                var previousText = current.itemText
                while !remaining.isEmpty {
                    if Task.isCancelled || ProcessInfo.processInfo.isLowPowerModeEnabled { return }
                    let ranked = await AutomixQueueRanker.shared.rank(
                        currentPath: previousPath,
                        candidatePaths: remaining.map(\.path),
                        currentText: previousText,
                        candidateTexts: remaining.map(\.text),
                        crossfadeSeconds: fade, skipVocals: skipVocals
                    )
                    var rankOrder: [Int] = []
                    for raw in ranked {
                        let candidateIndex = Int(raw)
                        guard remaining.indices.contains(candidateIndex) else { continue }
                        rankOrder.append(candidateIndex)
                    }
                    guard let selectedIndex = rankOrder.first else { break }
                    let selected = remaining.remove(at: selectedIndex)
                    analyzedChain.append(selected.position)
                    previousPath = selected.path
                    previousText = selected.text
                }
            }

            if let currentPath, FileManager.default.fileExists(atPath: currentPath) {
                for positions in [Array(autoplayPositions.prefix(12))] {
                    var paths: [String] = []
                    var texts: [String] = []
                    var available: [Int] = []
                    for position in positions {
                        if Task.isCancelled || ProcessInfo.processInfo.isLowPowerModeEnabled { return }
                        let entry = snapshot[position]
                        let path: String?
                        if entry.isLocal, FileManager.default.fileExists(atPath: entry.source) {
                            path = entry.source
                        } else if entry.source.hasPrefix("yt:"), let id = entry.videoId {
                            path = await StreamFileCache.shared.path(for: id, allowGrowing: false)
                        } else { path = nil }
                        if let path, FileManager.default.fileExists(atPath: path) {
                            paths.append(path)
                            texts.append(entry.itemText)
                            available.append(position)
                        }
                    }
                    guard !Task.isCancelled else { return }
                    if paths.count > 1 {
                        let ranked = await AutomixQueueRanker.shared.rank(
                            currentPath: currentPath, candidatePaths: paths,
                            currentText: current.itemText, candidateTexts: texts,
                            crossfadeSeconds: fade, skipVocals: skipVocals
                        )
                        for (rank, value) in ranked.enumerated() {
                            let candidate = Int(value)
                            if available.indices.contains(candidate) {
                                transitionFits[available[candidate]] = 1 - Double(rank) / Double(max(1, available.count - 1))
                            }
                        }
                    }
                }
            }
            if !listPositions.isEmpty {
                PlaybackDebugLog.shared.record(
                    "AutoMix list window rows=\(listPositions.count) analyzedTracks=\(analyzedTracks) candidateBytes=\(analyzedBytes) networkBytes=0 budgetSkipped=\(skippedForBudget)"
                )
            }
            guard let self, !Task.isCancelled, self.sequencingGeneration == generation,
                  PlaybackPreparationPolicy.allowsExtraAnalysis(
                    active: self.state == .playing || self.state == .buffering,
                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
                  ),
                  self.automixSequencingEnabled, self.queue == snapshot, self.playingIndex == index,
                  self.playGeneration == playbackGeneration, self.current?.id == current.id,
                  PageSession.generation() == sessionGeneration else { return }
            self.settledAutoplayIds.formUnion(autoplayPositions.map { snapshot[$0].id })
            let scores = transitionFits.isEmpty ? fallback : self.tasteScores(snapshot, transitionFits: transitionFits)
            var ordered = snapshot
            let analyzedPositions = analyzedChain.sorted()
            ordered = PlaybackQueuePolicy.replacing(
                ordered, at: analyzedPositions, with: analyzedChain.map { snapshot[$0] }
            )
            ordered = PlaybackQueuePolicy.replacing(
                ordered, at: autoplayPositions,
                with: PlaybackQueuePolicy.ranked(autoplayPositions, scores: scores).map { snapshot[$0] }
            )
            guard ordered != self.queue else { return }
            self.queue = ordered
            self.persistSession()
            self.syncEngineQueueNext()
        }
    }

    /// Clears AutoPlay's tail for the duration of repeat-all, keeping it to put back.
    func stashAutoplayTracks() {
        if !repeatAllStash.isEmpty { return }
        let seed = current?.id
        var kept: [QueueEntry] = []
        var dropped: [QueueEntry] = []
        for (i, entry) in queue.enumerated() {
            // Never pull the playing item or anything before it out of the loop.
            if i <= playingIndex || !entry.fromAutoplay {
                kept.append(entry)
            } else {
                dropped.append(entry)
            }
        }
        guard !dropped.isEmpty else { return }
        queue = kept
        repeatAllStash = dropped
        repeatAllStashSeed = seed
        persistSession()
    }

    /// Puts the stashed AutoPlay tracks back when repeat-all ends.
    func restoreAutoplayTracks() {
        let stashed = repeatAllStash
        let seed = repeatAllStashSeed
        repeatAllStash = []
        repeatAllStashSeed = nil
        guard !stashed.isEmpty, autoplayEnabled else { return }
        guard current?.id == seed else { return }
        let present = Set(queue.map(\.id))
        let restored = stashed.filter { !present.contains($0.id) }
        guard !restored.isEmpty else { return }
        queue.append(contentsOf: restored)
        persistSession()
    }

    private struct SongDTO: Codable {
        let videoId: String
        let title: String
        let artist: String
        let thumbnailUrl: String?
        let durationText: String?
        let albumName: String?
        let artistId: String?
        let albumId: String?
        let isVideo: Bool?
    }

    func publishPresence() {
        guard PlatformSettings.shared.getBoolean(key: "discord_rpc_enabled", default: true) else { return }
        guard let current else { return }
        let speed = PlatformSettings.shared.getFloat(key: "playback_speed", default: 1)
        let videoId = current.source.hasPrefix("yt:") ? String(current.source.dropFirst(3)) : nil
        DiscordGateway.shared.updatePresence(
            title: current.title, artist: current.artist, album: current.albumName,
            positionMs: Swift.Int64(position * 1000), durationMs: Swift.Int64(duration * 1000),
            speed: speed, videoId: videoId
        )
    }

    // ---- Quality upgrade / Automix UI state ---------------------------------
}

/// Hält das Skip-Profil aus dem Hörverlauf bereit. Der Verlauf liegt in
/// Monatsdateien; das Lesen läuft im Hintergrund und höchstens alle zehn
/// Minuten, damit eine Empfehlung nie auf die Platte warten muss. Bis zur
/// ersten Berechnung gilt ein leeres Profil: die Radio-Reihenfolge bleibt.
final class RecommendationTasteCache: @unchecked Sendable {
    static let shared = RecommendationTasteCache()
    private static let refreshInterval: TimeInterval = 10 * 60
    /// Nur die letzten 90 Tage zählen; ein alter Geschmack soll nicht ewig sperren.
    private static let window: TimeInterval = 90 * 24 * 60 * 60

    private let lock = NSLock()
    private var profile = RecommendationTaste.Profile()
    private var computedAt: Date?
    private var refreshing = false

    func current(now: Date = Date()) -> RecommendationTaste.Profile {
        lock.lock()
        let value = profile
        let stale = computedAt.map { now.timeIntervalSince($0) > Self.refreshInterval } ?? true
        let start = stale && !refreshing
        if start { refreshing = true }
        lock.unlock()
        if start {
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.refresh() }
        }
        return value
    }

    private func refresh() {
        let now = Date()
        let outcomes = PlayHistoryLog.shared
            .events(from: now.addingTimeInterval(-Self.window), to: now.addingTimeInterval(60))
            .map { RecommendationTaste.Outcome(trackId: $0.trackId, artist: $0.artist, skipped: $0.skipped) }
        let next = RecommendationTaste.profile(outcomes)
        lock.lock()
        profile = next
        computedAt = now
        refreshing = false
        lock.unlock()
    }
}
