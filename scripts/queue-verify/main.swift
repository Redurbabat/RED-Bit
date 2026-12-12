import Foundation

// Only the snapshot's enum dependency is needed by this standalone Mac check.
enum PlaybackController {
    enum RepeatMode: Int { case off, all, one }
}
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
    checks += 1
}
func track(_ id: String, order: Int? = nil, autoplay: Bool = false) -> QueueEntry {
    var entry = QueueEntry.youtube(videoId: id, title: id, artist: "Artist", fromAutoplay: autoplay)
    entry.contextOrder = order
    return entry
}
let queue = [track("played", order: 0), track("selected", order: 1),
             track("manual"), track("low", order: 2), track("high", order: 3),
             track("suggestion", autoplay: true)]
let scores = [0.0, 0, 100, 0.1, 0.9, 100]
let ordered = PlaybackQueuePolicy.orderList(queue, after: 1, automix: true, shuffle: true, scores: scores)
check(ordered.map(\.id) == ["played", "selected", "manual", "high", "low", "suggestion"], "Automix wins and only sequences unplayed list slots")
let rollingQueue = [
    track("now", order: 0), track("committed-a", order: 1), track("committed-b", order: 2),
    track("manual"), track("window-a", order: 3), track("window-b", order: 4),
    track("window-c", order: 5), track("recommendation", autoplay: true)
]
check(PlaybackQueuePolicy.rollingListWindow(rollingQueue, after: 0) == [4, 5, 6], "Rolling analysis starts after the two committed queue rows and skips manual and autoplay rows")
let longRollingQueue = (0..<16).map { track("rolling-\(String($0))", order: $0) }
check(PlaybackQueuePolicy.rollingListWindow(longRollingQueue, after: 0) == Array(3..<13), "Rolling analysis is capped at ten list rows")
let analyzedOnly = PlaybackQueuePolicy.replacing(
    rollingQueue, at: [4, 6], with: [rollingQueue[6], rollingQueue[4]]
)
check(analyzedOnly[4...6].map(\.id) == ["window-c", "window-b", "window-a"], "Only analyzed rows move, and only among their original slots")
check(PlaybackQueuePolicy.orderList(queue, after: 1, automix: true, shuffle: false, scores: scores) == ordered, "Shuffle preference cannot override Automix")
check(PlaybackQueuePolicy.orderList(ordered, after: 1, automix: false, shuffle: false, scores: scores) == queue, "Ordered mode restores upcoming source order without rewinding history")
check(PlaybackQueuePolicy.orderList(queue, after: 1, automix: true, shuffle: false, scores: Array(repeating: 0, count: queue.count)) == queue, "Equal affinity preserves source order")
var sawShuffle = false
for _ in 0..<30 {
    let shuffled = PlaybackQueuePolicy.orderList(queue, after: 1, automix: false, shuffle: true, scores: scores)
    check(Array(shuffled.prefix(3)) == Array(queue.prefix(3)) && shuffled.last == queue.last, "Shuffle preserves played, selected, manual and autoplay rows")
    check(Set(shuffled[3...4].map(\.id)) == ["low", "high"], "Shuffle keeps every list candidate")
    sawShuffle = sawShuffle || shuffled != queue
}
check(sawShuffle, "Shuffle reorders eligible tracks when Automix is off")
let duplicateManual = [track("seed", order: 0), track("same"), track("same", order: 1), track("best", order: 2)]
let duplicateOrdered = PlaybackQueuePolicy.orderList(duplicateManual, after: 0, automix: true, shuffle: false, scores: [0, 0, 0, 1])
check(duplicateOrdered[1].contextOrder == nil && duplicateOrdered[2].id == "best", "A manual copy of a list song stays protected")
let shuffledSeed = PlaybackQueuePolicy.startingWith(queue, seed: 4)
check(shuffledSeed.first?.id == "high" && Set(shuffledSeed.map(\.id)) == Set(queue.map(\.id)), "A random Shuffle seed keeps all earlier candidates")
let mixed = [track("played-auto", autoplay: true), track("seed"), track("manual"), track("old-auto", autoplay: true)]
check(PlaybackQueuePolicy.appendingFill(mixed, extras: [track("new-1", autoplay: true), track("manual", autoplay: true)]).map(\.id) == mixed.map(\.id) + ["new-1"], "A fill appends only, never removes, reorders or duplicates")
check(PlaybackQueuePolicy.fillRoom(mixed, after: 1) == PlaybackQueuePolicy.autoplayTarget - PlaybackQueuePolicy.autoplayIndices(mixed, after: 1).count, "Fill room counts only upcoming recommendations")
check(!PlaybackQueuePolicy.shouldRefillAutoplay(upcomingCount: 3), "Natural handoff leaves a three-item queue alone")
check(PlaybackQueuePolicy.shouldRefillAutoplay(upcomingCount: 2), "Natural handoff refills below the three-item watermark")
func context(_ source: String = "yt:seed", index: Int = 0, generation: UInt64 = 1, edit: UInt64 = 0, session: Int64 = 1) -> AutoplayRefreshState.Context {
    .init(source: source, index: index, playbackGeneration: generation, queueEditRevision: edit, sessionGeneration: session)
}
var refresh = AutoplayRefreshState()
let initial = context()
let request = refresh.begin(initial)!
check(refresh.begin(initial) == nil, "Arming the engine repeatedly coalesces recommendation requests")
check(refresh.accepts(request, current: initial), "Current request can install recommendations")
for changed in [context("yt:next", index: 1), context(index: 1), context(generation: 2), context(edit: 1), context(session: 2)] {
    check(!refresh.accepts(request, current: changed), "Selection, skip/back, queue or account changes reject stale replies")
}
let rated = refresh.begin(initial, force: true)!
check(!refresh.accepts(request, current: initial) && refresh.accepts(rated, current: initial), "A successful rating supersedes the old request even with the same seed")
check(!refresh.shouldRetry(request), "A superseded reply is never retried")
check((1...AutoplayRefreshState.maxRetries).allSatisfy { _ in refresh.shouldRetry(rated) }, "A reply that landed mid-load is retried while it is the newest request")
check(!refresh.shouldRetry(rated), "Retries stop at the budget")
refresh.noteFilled()
check(refresh.shouldRetry(rated), "A landed fill restores the retry budget")
refresh.invalidate()
check(!refresh.accepts(rated, current: initial), "Disabling autoplay or entering repeat-all invalidates pending recommendations")
check(!refresh.shouldRetry(rated), "An invalidated request is not retried")
let endWait = AutoplayEndWait(context: initial, now: 100)
check(endWait.decision(current: initial, now: 100, waiting: true, hasNext: false) == .wait, "Autoplay waits for a late reply at natural queue end")
check(endWait.decision(current: initial, now: 119, waiting: true, hasNext: true) == .advance, "Late recommendations resume playback inside the grace period")
check(endWait.decision(current: initial, now: 120, waiting: true, hasNext: true) == .finish, "Expired autoplay wait cannot restart playback")
check(endWait.decision(current: initial, now: 101, waiting: false, hasNext: true) == .cancel, "Pause or superseded selection cancels autoplay wait")
check(endWait.decision(current: context(edit: 1), now: 101, waiting: true, hasNext: true) == .finish, "Queue edit invalidates pending autoplay wait")
check(endWait.decision(current: context(session: 2), now: 101, waiting: true, hasNext: true) == .finish, "Account change invalidates pending autoplay wait")
check(endWait.decision(current: nil, now: 101, waiting: true, hasNext: true) == .finish, "Disabled autoplay or missing context terminates wait")
let now = 1_800_000_000_000.0
let fresh = PlaybackQueuePolicy.score(transitionFit: nil, affinity: 0, playedAt: nil, now: now)
check(fresh > PlaybackQueuePolicy.score(transitionFit: nil, affinity: 0, playedAt: now - 1000, now: now), "Freshness works without audio analysis")
check(PlaybackQueuePolicy.score(transitionFit: nil, affinity: 1, playedAt: nil, now: now) > fresh, "Listening affinity works without audio analysis")
check(PlaybackQueuePolicy.score(transitionFit: 1, affinity: 0, playedAt: nil, now: now) > fresh, "Available transition analysis contributes to ordering")
for (origin, hasQueue, stopped, audible, expected) in [
    ("list", true, false, true, PlaybackQueuePolicy.HeroState.playing),
    ("list", true, false, false, .paused), ("other", true, false, true, .inactive),
    ("list", true, true, false, .inactive), ("list", false, false, true, .inactive)
] {
    check(PlaybackQueuePolicy.heroState(origin: origin, listID: "list", hasQueue: hasQueue, stopped: stopped, playingOrBuffering: audible) == expected, "Hero reflects playing/buffering, pause, stopped and different-list state")
}
let initialContextWindow = PlaybackQueueWindow.initialRange(count: 100, selectedIndex: 40)
check(initialContextWindow == 39..<66, "Detail playback starts with one previous, current, and 25 upcoming entries")
check(PlaybackQueueWindow.initialRange(count: 100, selectedIndex: 0) == 0..<26, "First detail track still materializes 25 upcoming entries")
check(PlaybackQueueWindow.appendCount(upcomingCount: 13, canonicalRemaining: 100) == 0, "Context window waits above the 12-entry low water")
check(PlaybackQueueWindow.appendCount(upcomingCount: 12, canonicalRemaining: 100) == 13, "Context window tops back up to 25 at low water")
check(PlaybackQueueWindow.appendCount(upcomingCount: 12, canonicalRemaining: 3) == 3, "Context window drains the canonical page before continuation")
check(PlaybackQueueWindow.shouldFetchContinuation(upcomingCount: 12, canonicalRemaining: 0, hasContinuation: true), "Playback requests continuation only after canonical songs run out at low water")
check(!PlaybackQueueWindow.shouldFetchContinuation(upcomingCount: 13, canonicalRemaining: 0, hasContinuation: true), "Playback does not fetch continuation above low water")
check(AutoplayEmptyPolicy.waitSeconds(forFailureCount: 1) == 2, "First empty radio answer gets a two-second retry")
check(AutoplayEmptyPolicy.waitSeconds(forFailureCount: 2) == 15, "Later empty answers use the 15-second watchdog")
check(AutoplayEmptyPolicy.seedIndex(currentIndex: 3, failureCount: 2) == 2, "Watchdog falls back to the previous queue song")
check(AutoplayEmptyPolicy.seedIndex(currentIndex: 0, failureCount: 4) == 0, "Watchdog never goes before queue start")
let defaults = UserDefaults.standard
let previousSnapshot = defaults.object(forKey: "redbit_last_played")
defer {
    if let previousSnapshot { defaults.set(previousSnapshot, forKey: "redbit_last_played") }
    else { defaults.removeObject(forKey: "redbit_last_played") }
}
var contextVideo = track("context-video", order: 1)
contextVideo.isVideo = true
LastPlayed.save(
    tracks: ordered, index: 1, position: 42, repeatMode: .one, shuffleEnabled: true,
    volume: 0.8, contextID: "list", contextTitle: "Album",
    contextEntries: [track("context-a", order: 0), contextVideo],
    orderedContextEntries: [contextVideo, track("context-a", order: 0)],
    contextContinuation: "next-page", contextCursor: 1, contextBaseIndex: 2
)
let restored = LastPlayed.load()!
check(restored.contextID == "list" && restored.contextTitle == "Album", "Origin is saved atomically with the queue")
check(restored.tracks == ordered && restored.index == 1 && restored.position == 42 && restored.shuffleEnabled, "Order, provenance and playback state survive restore")
check(restored.contextEntries.map(\.id) == ["context-a", "context-video"] && restored.orderedContextEntries.map(\.id) == ["context-video", "context-a"], "Canonical and playback-ordered context survive restore")
check(restored.contextEntries.last?.isVideo == true, "Video metadata survives context restore")
check(restored.contextContinuation == "next-page" && restored.contextCursor == 1 && restored.contextBaseIndex == 2, "Continuation and rolling window cursors survive restore")
var old = try JSONSerialization.jsonObject(with: defaults.data(forKey: "redbit_last_played")!) as! [String: Any]
old.removeValue(forKey: "contextID")
old.removeValue(forKey: "contextTitle")
old.removeValue(forKey: "contextEntries")
old.removeValue(forKey: "orderedContextEntries")
old.removeValue(forKey: "contextContinuation")
old.removeValue(forKey: "contextCursor")
old.removeValue(forKey: "contextBaseIndex")
old["tracks"] = (old["tracks"] as! [[String: Any]]).map { track in
    var track = track; track.removeValue(forKey: "contextOrder"); return track
}
defaults.set(try JSONSerialization.data(withJSONObject: old), forKey: "redbit_last_played")
check(LastPlayed.load()?.contextID == nil && LastPlayed.load()?.tracks.count == queue.count, "Older snapshots remain readable")
print("PASS \(checks) queue, recommendation, sequencing, hero and restore checks")

// Empfehlungen und Hörverlauf (Nutzerwunsch 12.12.2026: „wenige und schlechte Songs“).
func outcome(_ id: String, _ artist: String, skipped: Bool) -> RecommendationTaste.Outcome {
    .init(trackId: id, artist: artist, skipped: skipped)
}
let tasteHistory: [RecommendationTaste.Outcome] = [
    outcome("nope", "Band A", skipped: true), outcome("nope", "Band A", skipped: true),
    outcome("once", "Band A", skipped: true), outcome("once", "Band A", skipped: false),
    outcome("loved", "Band B", skipped: false), outcome("loved", "Band B", skipped: true),
    outcome("x1", "Skipper feat. Someone", skipped: true), outcome("x2", "Skipper", skipped: true),
    outcome("x3", "Skipper & Friend", skipped: true), outcome("x4", "Skipper - Topic", skipped: false),
]
let tasteProfile = RecommendationTaste.profile(tasteHistory)
check(tasteProfile.skippedTracks == ["nope"], "Nur ein Song, der zweimal von zweimal übersprungen wurde, fällt weg; ein einzelner Sprung sperrt nichts")
check(tasteProfile.avoidedArtists == ["band a", "skipper"], "Künstler mit 3 von 4 Sprüngen kommen ans Ende, über Schreibweisen wie „feat.“, „&“ und „- Topic“ hinweg")
check(!tasteProfile.avoidedArtists.contains("band b"), "Ein Künstler mit nur zwei Starts bleibt unberührt")
let tasteCandidates = [
    track("fresh-1"), track("nope"),
    QueueEntry.youtube(videoId: "skip-artist", title: "t", artist: "Skipper, Other", fromAutoplay: true),
    track("fresh-2"),
]
let refined = RecommendationTaste.refine(tasteCandidates, profile: tasteProfile, id: \.id, artist: \.artist)
check(refined.map(\.id) == ["fresh-1", "fresh-2", "skip-artist"], "Unerwünschte Songs fallen weg, gemiedene Künstler kommen ans Ende, sonst bleibt die Radio-Reihenfolge")
check(RecommendationTaste.refine(tasteCandidates, profile: .init(), id: \.id, artist: \.artist).map(\.id)
      == tasteCandidates.map(\.id), "Ohne Hörverlauf bleibt die Radio-Antwort unverändert")
check(PlaybackQueuePolicy.autoplayTarget == 15, "AutoPlay hält 15 Empfehlungen im Voraus bereit")
print("RecommendationTaste: OK")
