import Foundation

@main enum HomeDiscoveryChecks {
    static func song(_ suffix: Int, title: String? = nil, video: Bool = false) -> QueueEntry {
        .youtube(videoId: String(format: "track%06d", suffix), title: title ?? "Song \(suffix)", artist: "Artist", isVideo: video)
    }

    @MainActor static func main() async throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 19))!
        assert(HomeDayPart.at(date, calendar: calendar) == .evening)
        assert(HomeDayPart.at(calendar.date(byAdding: .hour, value: 5, to: date)!, calendar: calendar) == .night)
        assert(HomeMediaFilter.all.includes(video: true) && HomeMediaFilter.music.includes(video: false))
        assert(!HomeMediaFilter.music.includes(video: true) && !HomeMediaFilter.videos.includes(video: false))
        let history = [song(1), song(2)]
        let feed = [song(1), song(3), song(4), song(5, title: "SONG 1"), song(6, video: true)]
        let first = HomeMixBuilder.build(history: history, feed: feed, mood: .balanced, date: date, calendar: calendar)
        let second = HomeMixBuilder.build(history: history, feed: feed, mood: .balanced, date: date.addingTimeInterval(30), calendar: calendar)
        assert(first.map(\.id) == second.map(\.id))
        assert(first.count == 4 && Set(first.map(\.id)).count == 4)
        assert(!first.contains { $0.isVideo })
        let curious = HomeMixBuilder.build(history: history, feed: feed, mood: .curious, date: date, calendar: calendar)
        assert(Set(curious.map(\.id)) == Set([song(3).id, song(4).id]))
        assert(HomeMixBuilder.build(history: [], feed: [], mood: .familiar, date: date).isEmpty)
        assert(HomeMixBuilder.build(history: history, feed: feed, mood: .balanced, date: date, limit: 0).isEmpty)
        assert(HomeMixBuilder.build(history: history, feed: feed, mood: .balanced, date: date, limit: 2).count == 2)
        let oldSongs = (10..<40).map { song($0) }
        let newSongs = (40..<100).map { index in
            QueueEntry.youtube(videoId: String(format: "track%06d", index), title: "Song \(index)", artist: "Artist \(index % 6)")
        }
        let oldIDs = Set(oldSongs.map(\.id))
        let varied = HomeMixBuilder.build(history: oldSongs, feed: newSongs, mood: .balanced,
            date: date, calendar: calendar, limit: 24)
        assert(varied.count == 24 && varied.filter { !oldIDs.contains($0.id) }.count == 17)
        let familiarMix = HomeMixBuilder.build(history: oldSongs, feed: newSongs, mood: .familiar,
            date: date, calendar: calendar, limit: 24)
        assert(familiarMix.filter { !oldIDs.contains($0.id) }.count == 8)
        let rotated = HomeMixBuilder.build(history: oldSongs, feed: newSongs, mood: .balanced,
            date: date, calendar: calendar, rotation: 1, limit: 24)
        assert(rotated.map(\.id) != varied.map(\.id))
        let newOnly = HomeMixBuilder.build(history: oldSongs, feed: newSongs, mood: .curious,
            date: date, calendar: calendar, limit: 6)
        assert(Set(newOnly.map(\.artist)).count == 6)
        let scarce = HomeMixBuilder.build(history: oldSongs, feed: [], mood: .balanced, date: date, limit: 24)
        assert(scarce.count == 24 && Set(scarce.map(\.id)).count == 24)
        assert(HomeMixBuilder.build(history: oldSongs, feed: [], mood: .curious, date: date).isEmpty)
        assert(HomeMixBuilder.build(history: [], feed: newSongs, mood: .familiar, date: date).count == 24)
        assert(HomeMixBuilder.build(history: [], feed: newSongs + newSongs, mood: .curious, date: date, limit: 100).count == 60)
        let now = date.timeIntervalSince1970
        let liked = QueueEntry.youtube(videoId: "track000501", title: "Liked", artist: "Favorite")
        let skipped = QueueEntry.youtube(videoId: "track000502", title: "Skipped", artist: "Favorite")
        let next = QueueEntry.youtube(videoId: "track000503", title: "Next", artist: "Other")
        let unfinished = QueueEntry.youtube(videoId: "track000504", title: "Current", artist: "Other")
        let learned = HomeTasteProfile.learn([
            .init(entry: liked, start: now - 900, end: now - 600, milliseconds: 300_000, completed: true),
            .init(entry: skipped, start: now - 400, end: now - 390, milliseconds: 10_000, completed: false),
            .init(entry: next, start: now - 389, end: now - 100, milliseconds: 289_000, completed: true),
            .init(entry: unfinished, start: now - 10, end: now, milliseconds: 10_000, completed: false)
        ], now: date)
        assert(learned.artistAffinity["favorite", default: 0] > 0)
        assert(learned.skipCounts[skipped.id] == 1 && learned.skipCounts[unfinished.id] == nil)
        assert(learned.score(liked, now: date) > learned.score(skipped, now: date))
        let freshFavorite = QueueEntry.youtube(videoId: "track000505", title: "New Favorite", artist: "Favorite")
        let unknown = QueueEntry.youtube(videoId: "track000506", title: "Unknown", artist: "Unknown")
        assert(HomeMixBuilder.build(history: [], feed: [liked, unknown, freshFavorite], mood: .curious,
            date: date, limit: 1, taste: learned).first?.id == freshFavorite.id)
        // Exakte Abnahme der beiden zeitlich abklingenden Abwertungen.
        // Tageszeit darf bei gleichen allgemeinen Vorlieben die Auswahl verbessern.
        var context = HomeTasteProfile()
        context.artistAffinity = ["favorite": 4, "unknown": 4]
        context.dayPartAffinity = [.morning: ["favorite": 4], .evening: ["unknown": 4]]
        let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date)!
        assert(context.score(freshFavorite, now: morning, calendar: calendar) > context.score(unknown, now: morning, calendar: calendar))
        assert(context.score(unknown, now: date, calendar: calendar) > context.score(freshFavorite, now: date, calendar: calendar))
        assert(HomeMixBuilder.build(history: [], feed: [freshFavorite, unknown], mood: .curious,
            date: morning, calendar: calendar, limit: 1, taste: context).first?.id == freshFavorite.id)
        let learnedContext = HomeTasteProfile.learn([
            .init(entry: liked, start: morning.timeIntervalSince1970 - 300, end: morning.timeIntervalSince1970,
                  milliseconds: 300_000, completed: true)
        ], now: date, calendar: calendar)
        assert(learnedContext.dayPartAffinity[.morning]?["favorite"] ?? 0 > 0)
        var musicFilter = HomeMusicFilter()
        precondition(musicFilter.includes(nil))
        musicFilter.languages = [.kurdish, .turkish]
        precondition(!musicFilter.includes(nil))
        precondition(!musicFilter.includes(.init(languages: [.english])))
        precondition(musicFilter.includes(.init(languages: [.kurdish])))
        musicFilter.genres = [.rap]
        precondition(!musicFilter.includes(.init(languages: [.kurdish])))
        precondition(musicFilter.includes(.init(languages: [.turkish], genres: [.rap])))
        var preferences = HomeMusicPreferences(filter: musicFilter)
        preferences.overrides["track"] = .init(languages: [.kurdish], genres: [])
        let tags = preferences.tags(for: "track", estimates: ["track": .init(languages: [.english], genres: [.rap])])
        precondition(tags?.languages == [.kurdish] && tags?.genres == [])
        precondition(!musicFilter.includes(tags))
        let encodedPreferences = try JSONEncoder().encode(preferences)
        precondition(HomeMusicPreferences.load(encodedPreferences) == preferences)
        precondition(HomeMusicPreferences.load(Data("bad".utf8)) == .init())
        precondition(HomeMusicLanguage.fromLyrics("Hello hello") == nil)
        precondition(HomeMusicGenre.fromArtistTags(["Hip-Hop", "jazz", "unknown"]) == [.rap, .hiphop, .jazz])
        // Synthetic, original language fixtures; no third-party lyrics.
        let kurmanji = "Ez ji te re dibêjim ku ez dixwazim bi te re bim. Hûn hevalên min in. Ez xwe dibînim di xewn û evîn de."
        let sorani = "تۆ خۆشەویستم من لە دڵم دەڵێم ئێمە هەموو ڕۆژ بە خۆشەویستی دەژین من تۆ دەبینم و دەگەڕێم بۆ تۆ"
        let turkish = "Ben seni çok seviyorum sevgilim. Gözlerin benim kalbim için bir dünya. Seni özlüyorum ve yarın sana geliyorum. Ben seni unutamam."
        precondition(HomeMusicLanguage.fromLyrics(kurmanji) == .kurdish)
        precondition(HomeMusicLanguage.fromLyrics(sorani) == .kurdish)
        precondition(HomeMusicLanguage.fromLyrics(turkish) == .turkish)
        precondition(HomeMusicLanguage.fromLyrics(kurmanji + " " + turkish) == nil)
        precondition(HomeMusicLanguage.fromLyrics("ez ez ez ez ez ez ez ez ez ez ez ez") == nil)
        precondition(HomeMusicLanguage.fromLyrics("Kurdish music Turkish pop") == nil)
        precondition(HomeMusicLanguage.fromLyrics("من به خانه می‌روم و امروز هوا خوب است. او دوست من است و ما در این شهر زندگی می‌کنیم. من می‌خواهم فردا به بازار بروم.") != .kurdish)
        precondition(HomeMusicLanguage.fromLyrics("أنا أحب الحياة وأذهب إلى البيت في المساء. نحن نعيش في هذه المدينة ونحب أن نلتقي بالأصدقاء في كل يوم جميل.") != .kurdish)
        precondition(HomeMusicLanguage.allCases.count == 38)
        precondition(HomeMusicGenre.allCases.count == 42)
        precondition(HomeMusicGenre.fromArtistTags(["House", "Folk", "K-Pop"]) == [.house, .traditional, .folk, .pop, .kpop])
        var expandedPreferences = HomeMusicPreferences()
        expandedPreferences.filter.languages = [.persian, .korean, .kurdish]
        expandedPreferences.filter.genres = [.soundtrack, .house]
        let expandedData = try JSONEncoder().encode(expandedPreferences)
        precondition(HomeMusicPreferences.load(expandedData) == expandedPreferences)
        precondition(expandedPreferences.filter.includes(.init(languages: [.korean], genres: [.house])))
        precondition(!expandedPreferences.filter.includes(.init(languages: [.english], genres: [.house])))
        var decay = HomeTasteProfile()
        decay.lastHeard[unknown.id] = now
        decay.priorRecommendations[unknown.id] = now
        assert(abs(decay.score(unknown, now: date) + 9.0) < 0.0001)
        assert(abs(decay.score(unknown, now: date.addingTimeInterval(1.5 * 86400)) + (2.0 + 5.0 * (1.0 - 1.5 / 7.0))) < 0.0001)
        assert(abs(decay.score(unknown, now: date.addingTimeInterval(7 * 86400))) < 0.0001)
        decay.lastHeard[unknown.id] = .nan
        decay.priorRecommendations[unknown.id] = .infinity
        assert(decay.score(unknown, now: date) == 0)
        var exposed = learned
        exposed.priorRecommendations = HomeTasteProfile.exposure([unknown.id: now - 8 * 86400],
            adding: [freshFavorite.id], now: date)
        assert(exposed.priorRecommendations[unknown.id] == nil)
        assert(exposed.score(freshFavorite, now: date) < learned.score(freshFavorite, now: date))
        assert(HomeTasteProfile.exposure([:], adding: (1000..<1400).map { song($0).id }, now: date).count == 300)
        print("BESTANDEN: Home-Filter, Tageszeit, stabile Auswahl, Modi, Video-/Aufnahme-Deduplikation, neue Anteile, Künstlerstreuung und Rotation, lokale Hörsignale und begrenzte Empfehlungshistorie")

        var registry = QueueDragRegistry()
        let ticket = registry.register(.track(song(1)), session: 1, now: 10)
        let encoded = try JSONEncoder().encode(ticket)
        let payload = String(decoding: encoded, as: UTF8.self)
        assert(!payload.contains("track") && !payload.contains("source") && !payload.contains("http"))
        let decoded = try JSONDecoder().decode(QueueDragTicket.self, from: encoded)
        assert(registry.claim(decoded, session: 1, now: 20) != nil)
        assert(registry.claim(ticket, session: 1, now: 21) == nil)
        let stale = registry.register(.track(song(2)), session: 1, now: 30)
        assert(registry.claim(stale, session: 2, now: 31) == nil)
        let expired = registry.register(.track(song(3)), session: 2, now: 40)
        assert(registry.claim(expired, session: 2, now: 161) == nil)
        assert(registry.claim(QueueDragTicket(token: UUID()), session: 2, now: 162) == nil)
        print("BESTANDEN: Einmal-Drag ohne Mediendaten, Kontogrenze, Ablauf und unbekannte Tickets")

        func page(_ entries: [QueueEntry], next: String? = nil) -> DetailPageModel {
            DetailPageModel(title: "Album", songs: entries.map { .init(entry: $0) }, continuation: next)
        }
        func reset(_ pages: [DetailPageModel]) {
            InnertubeDetail.shared.pages = pages; InnertubeDetail.shared.onPage = nil
            PartyStore.shared.inParty = false; NetworkQuality.shared.connected = true; DetailPageModel.offline = nil
        }
        let controller = PlaybackController(); controller.queue = [song(90)]
        reset([page([song(1), song(2)], next: "page2"), page([song(3)])])
        let receipt = try await QueueNextAction.insert(.collection(browseID: "MPRE1", title: "Album"), into: controller)
        assert(receipt.count == 3 && controller.queue.map(\.id) == [song(90), song(1), song(2), song(3)].map(\.id))
        assert(controller.loads == 0 && controller.current?.id == song(90).id)
        let before = controller.queue
        reset([page([song(4)], next: "missing")])
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Partial"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)], next: "loop"), page([song(5)], next: "loop")])
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Loop"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page((0..<501).map { song($0) })])
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Huge"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)])]); InnertubeDetail.shared.onPage = { controller.playGeneration += 1 }
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Stale"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)])]); InnertubeDetail.shared.onPage = { PageSession.value += 1 }
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Account"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)])]); InnertubeDetail.shared.onPage = { controller.queueEditRevision += 1 }
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Queue"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)])]); InnertubeDetail.shared.onPage = { PartyStore.shared.inParty = true }
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Party"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([page([song(4)])])
        let cancelled = Task { @MainActor in
            try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Cancel"), into: controller)
        }
        InnertubeDetail.shared.onPage = { cancelled.cancel() }
        do { _ = try await cancelled.value; assertionFailure() }
        catch is CancellationError { assert(controller.queue == before) }
        catch { assertionFailure("Abbruch muss als Cancellation enden") }
        reset((0..<22).map { page([song($0)], next: "page\($0)") })
        do { _ = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Pages"), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([]); NetworkQuality.shared.connected = false; DetailPageModel.offline = page([song(8), song(9)])
        let offline = try await QueueNextAction.insert(.collection(browseID: "MPRE2", title: "Offline"), into: controller)
        assert(offline.count == 2 && controller.queue[1].id == song(8).id)
        controller.queue = before
        reset([]); PartyStore.shared.inParty = true
        do { _ = try await QueueNextAction.insert(.track(song(1)), into: controller); assertionFailure() }
        catch { assert(controller.queue == before) }
        reset([])
        _ = try await QueueNextAction.insert(.track(song(7)), into: controller)
        assert(controller.queue[1].id == song(7).id && controller.current?.id == song(90).id)
        let idle = PlaybackController(); idle.isIdle = true
        _ = try await QueueNextAction.insert(.track(song(8)), into: idle)
        assert(idle.current?.id == song(8).id && idle.loads == 1)
        print("BESTANDEN: Produktions-Queue-Aktion und Batch-Reihenfolge, Teillisten, Schleifen, Grenzen, veraltete Auswahl, Konto und Party")

        let card = ShelfCard(title: "Album", browseId: "MPRE1")
        assert(card.supportsCollectionPeek)
        assert(!ShelfCard(title: "Artist", browseId: "UC123").supportsCollectionPeek)
        let paired = ShelfCard(title: "Track or collection", videoId: song(1).id, browseId: "MPRE1")
        if case .collection? = paired.queueDragTarget(preferTrack: false) {} else { assertionFailure() }
        if case .track? = paired.queueDragTarget(preferTrack: true) {} else { assertionFailure() }
        let peek = AlbumPeekModel()
        reset([page([song(1), song(2), song(3), song(4)])])
        await peek.load(card)
        if case .loaded(let entries) = peek.phase { assert(entries.count == 3) } else { assertionFailure() }
        reset([]); await peek.load(card)
        if case .failed = peek.phase {} else { assertionFailure() }
        reset([page([song(8)])]); InnertubeDetail.shared.onPage = { PageSession.value += 1 }
        await peek.load(card)
        if case .loaded = peek.phase { assertionFailure("Fremde Kontoantwort übernommen") }
        let model = HomeDiscoveryModel()
        model.advanceMix(); assert(model.mixRotation == 1)
        model.clear(); assert(model.mixRotation == 0)
        reset([]); PlaylistPinning.ids = []
        ListeningStore.shared.songs = [.init(id: song(1).id, title: "History", artist: "Artist", last: 10)]
        let shelves = [FeedShelf(title: "Feed", items: [ShelfCard(title: "Video", videoId: song(1).id, isVideo: true),
            ShelfCard(title: "Song", videoId: song(2).id), card])]
        await model.refresh(shelves: shelves, session: PageSession.generation())
        assert(model.history.isEmpty && model.feedTracks.count == 1 && model.collections.count == 1)
        InnertubeFeed.shared.shelves = [FeedShelf(title: "Explore", items: [ShelfCard(title: "New", videoId: song(8).id)])]
        await model.discoverMore(session: PageSession.generation())
        assert(model.recommendationTracks.contains { $0.id == song(8).id })
        await model.discoverMore(session: PageSession.generation() - 1)
        assert(model.extraTracks.count == 1)
        InnertubeFeed.shared.shelves = []
        await model.refresh(shelves: shelves, session: PageSession.generation() - 1)
        assert(model.feedTracks.isEmpty && model.history.isEmpty && model.collections.isEmpty && model.extraTracks.isEmpty)
        reset([page([song(3)])]); PlaylistPinning.ids = ["VLone", "VLtwo", "VLthree"]
        await model.refresh(shelves: [], session: PageSession.generation())
        assert(model.pins.count == 2 && model.pins[0].title == "Album")
        assert(model.pins[1].title == "Angeheftete Playlist" && model.pins[1].browseId == "VLtwo")
        reset([page([song(3)])]); InnertubeDetail.shared.onPage = { model.clear() }
        await model.refresh(shelves: [], session: PageSession.generation())
        assert(model.pins.isEmpty && !model.pinsLoading)
        print("BESTANDEN: Drei echte Preview-Titel, Fehler, Kontogrenze und Home-Datenmodell ohne Playback-Aufruf")
    }
}
