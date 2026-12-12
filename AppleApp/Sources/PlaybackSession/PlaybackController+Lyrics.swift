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

// Lyrics: fetching, providers, per-track choice and alignment.
extension PlaybackController {
    /// Nur vorhandene Marker lesen; keine Inferenz oder Netzwerkarbeit für die
    /// Darstellung starten. Ein Titelwechsel verwirft den alten Snapshot.
    func cachedLyricsBeats() async -> [Double] {
        guard let path = loadedSourcePath else { return [] }
        let found = await Task.detached(priority: .utility) { cachedBeatTimes(path: path) }.value
        guard !Task.isCancelled, loadedSourcePath == path else { return [] }
        return found
    }

    /// Misst Stimmhöhe, Klangfarbe und Pegel je Liedtextwort aus der bereits
    /// geladenen Datei (Audiozeit in Millisekunden). Streams ohne lokale Datei
    /// werden nicht erneut geladen; dann bleibt die Liste leer.
    func lyricVoiceShape(starts: [Swift.Int64], ends: [Swift.Int64]) async -> [ConstellationVoice] {
        guard let path = loadedSourcePath, !path.hasPrefix("http"),
              !starts.isEmpty, starts.count == ends.count else { return [] }
        let found = await Task.detached(priority: .utility) {
            lyricVoiceContour(path: path, startsMs: starts, endsMs: ends)
        }.value
        guard !Task.isCancelled, loadedSourcePath == path, found.count == starts.count else { return [] }
        return found.map {
            ConstellationVoice(energyDb: Double($0.energyDb), brightnessHz: Double($0.brightnessHz),
                               pitchHz: Double($0.pitchHz), pitchConfidence: Double($0.pitchConfidence))
        }
    }

    func fetchLyrics(for entry: QueueEntry) {
        lyricsAlignmentTask?.cancel()
        lyricsAlignmentTask = nil
        lyricsAligning = false
        lyricsAlignedLocally = false
        lyricsRequestGeneration &+= 1
        let requestGeneration = lyricsRequestGeneration
        lyricsNeedsDurationRefresh = false
        lyrics = []
        lyricsSourceLabel = nil
        // The picker starts from zero with the track: upstream resets the state
        // map whenever a new lookup begins.
        lyricsProviderStates = [:]
        lyricsProviderResults = [:]
        lyricsProviderChoice = Self.storedProviderChoice(for: entry.id)
        // Cleared rather than set: a new track has not been looked up yet, and a
        // stale "there are none" from the previous one would say so about this
        // one before anyone had asked.
        attemptedLyrics = false
        // A translation belongs to the lyric it was made from. Carrying it across
        // a track change would show one song's words over another's music, which is
        // worse than having no translation at all.
        lyricsTranslator.reset()
        // A remote library's file is "local" in the sense that it needs no download,
        // but its `source` is an `https` address and cannot be opened for tags. Asking
        // again here is what keeps a remote row from trying to read a URL as a file.
        let localPath = entry.isLocal && !entry.source.isEmpty && !entry.source.hasPrefix("http")
            ? entry.source
            : nil
        let allowNetwork = PlatformSettings.shared.getBoolean(key: "synced_lyrics", default: true)
        if !allowNetwork, localPath == nil {
            // Not a search that found nothing — a search that was never going to
            // be made, because the listener has lyrics off. "Unavailable" would
            // be a lie; the strip says nothing was looked for.
            lyricsLoading = false
            attemptedLyrics = true
            return
        }
        lyricsLoading = true
        // Offline-Vorrat: Schon einmal gefundene Zeilen erscheinen sofort, auch
        // ohne Netz. Die Suche läuft trotzdem; ein frischer Fund ersetzt sie.
        let cached = OfflineLyricsStore.shared.load(id: entry.id)
        if let cached {
            applyLyrics(cached.lines, label: cached.label, entry: entry, generation: requestGeneration)
        }
        // Compare provider timelines with the decoded audio that is playing.
        // Queue metadata can describe a longer video upload or another edition.
        let knownDuration = duration > 0 ? duration : entry.durationSeconds
        let durationMs = Swift.Int64(knownDuration * 1000)
        lyricsNeedsDurationRefresh = durationMs <= 0
        LyricsBridge.shared.fetchWithSourceStates(
            title: entry.title,
            artist: entry.artist,
            durationMs: durationMs,
            album: entry.albumName,
            videoId: entry.videoId,
            localPath: localPath,
            callback: AttributedLyricsAdapter { [weak self] _, label, lines in
                Task { @MainActor in
                    guard let self,
                          self.current?.id == entry.id,
                          self.lyricsRequestGeneration == requestGeneration
                    else { return }
                    // The listener's choice outranks the race: when both the
                    // winner and the chosen source have lines, the chosen one
                    // is what this track sings.
                    if lines.isEmpty, cached != nil {
                        // Offline oder nichts gefunden: der Vorrat bleibt stehen.
                        return
                    }
                    if !lines.isEmpty {
                        OfflineLyricsStore.shared.save(id: entry.id, label: label, lines: lines)
                    }
                    if let cached, cached.lines == lines, self.lyricsProviderChoice == nil {
                        // Gleicher Text wie im Vorrat: nicht noch einmal ausrichten.
                        self.lyricsSourceLabel = label.isEmpty ? nil : label
                        return
                    }
                    let chosen = self.lyricsProviderChoice
                    if let chosen, chosen != label,
                       let chosenLines = self.lyricsProviderResults[chosen], !chosenLines.isEmpty {
                        self.applyLyrics(chosenLines, label: chosen, entry: entry, generation: requestGeneration)
                        return
                    }
                    self.applyLyrics(lines, label: label, entry: entry, generation: requestGeneration)
                }
            },
            onSourceState: SourceStateAdapter { [weak self] source, label, state, lines in
                Task { @MainActor in
                    guard let self,
                          self.current?.id == entry.id,
                          self.lyricsRequestGeneration == requestGeneration
                    else { return }
                    self.lyricsProviderStates[source] = LyricsSourceState(state)
                    if let lines, !lines.isEmpty {
                        self.lyricsProviderResults[source] = lines
                    }
                }
            }
        )
    }

    /// One place for what a finished lookup does, so the race's winner and the
    /// listener's choice land the same way.
    private func applyLyrics(
        _ lines: [LyricLineDto],
        label: String,
        entry: QueueEntry,
        generation: UInt64
    ) {
        lyrics = lines
        lyricsSourceLabel = label.isEmpty ? nil : label
        lyricsLoading = false
        // The search finished either way, which is what the deck's
        // strip reads to tell "none" apart from "looking".
        attemptedLyrics = true
        if current?.id == entry.id {
            lyricsTranslator.runAutomaticallyIfEnabled(
                trackId: entry.id,
                lines: lines,
                appLanguage: AppLanguage.locale(for: AppLanguage.identifier()).identifier
            )
        }
        alignFetchedLyricsIfNeeded(
            lines,
            for: entry,
            requestGeneration: generation
        )
    }

    /// Applies a FOUND source the listener tapped, instantly, from the lines
    /// the race already brought back — upstream's `showLyricsResult` — and
    /// remembers the choice for this track across devices.
    func selectLyricsProvider(named source: String) {
        guard let lines = lyricsProviderResults[source], !lines.isEmpty,
              let entry = current else { return }
        lyricsProviderChoice = source
        Self.storeProviderChoice(source, for: entry.id)
        OfflineLyricsStore.shared.save(id: entry.id, label: source, lines: lines)
        lyricsRequestGeneration &+= 1
        applyLyrics(lines, label: source, entry: entry, generation: lyricsRequestGeneration)
    }

    // MARK: Per-track provider choice (O1)

    /// Provider choices sync through iCloud KVS and fall back to local defaults
    /// when cloud data is not available on this device.
    private static let lyricsChoiceStore: any LyricsChoiceStore = UbiquitousLyricsChoiceStore()

    private static func storedProviderChoice(for videoId: String) -> String? {
        lyricsChoiceStore.choice(for: videoId)
    }

    private static func storeProviderChoice(_ source: String, for videoId: String) {
        lyricsChoiceStore.remember(source, for: videoId)
    }

    /// Fill in missing word timestamps in the background. The fetched text stays
    /// the authority; local speech recognition only contributes candidate word
    /// times, and the shared aligner rejects transcript words that do not match.
    func alignFetchedLyricsIfNeeded(
        _ lines: [LyricLineDto],
        for entry: QueueEntry,
        requestGeneration: UInt64
    ) {
        guard lines.contains(where: { !$0.isGap && $0.words.isEmpty }),
              let source = loadedSourcePath,
              !source.isEmpty
        else { return }

        let trackDuration = duration > 0 ? duration : entry.durationSeconds
        guard trackDuration > 0 else { return }
        let engine = self.engine
        let headers = loadedSourceHeaders
        let decode: LyricsAudioAligner.Decode = { start, length in
            guard let region = engine.decodeRegionWithHeaders(
                source: source,
                startSeconds: start,
                durationSeconds: length,
                mono: true,
                headers: headers
            ) else { return nil }
            return LyricsAudioAligner.Region(
                samples: region.samples,
                sampleRate: Double(region.sampleRate),
                startSeconds: region.startSeconds
            )
        }

        lyricsAligning = true
        lyricsAlignmentTask = Task { @MainActor [weak self] in
            let aligned = await LyricsAudioAligner.align(
                lines: lines,
                durationSeconds: trackDuration,
                decode: decode,
                onUpdate: { [weak self] updated in
                    guard let self,
                          self.current?.id == entry.id,
                          self.lyricsRequestGeneration == requestGeneration
                    else { return }
                    self.lyrics = updated
                }
            )
            guard let self,
                  self.current?.id == entry.id,
                  self.lyricsRequestGeneration == requestGeneration
            else { return }
            self.lyricsAligning = false
            // The mark is the honest one: it says the word timings came from
            // this app's ears, not the provider's, so a listener who finds a
            // badly-synced line knows whom to tell.
            self.lyricsAlignedLocally = aligned
            self.lyricsAlignmentTask = nil
            NSLog("[RED Bit] local lyric alignment %@ for %@",
                  aligned ? "added word timings" : "found no confident word matches",
                  entry.title)
        }
    }
}
