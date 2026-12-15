import Foundation
import NaturalLanguage

enum HomeMusicLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case kurdish, turkish, german, english, arabic, french, spanish, instrumental
    var id: String { rawValue }
    var title: String {
        switch self {
        case .kurdish: "Kurdisch"
        case .turkish: "Türkisch"
        case .german: "Deutsch"
        case .english: "Englisch"
        case .arabic: "Arabisch"
        case .french: "Französisch"
        case .spanish: "Spanisch"
        case .instrumental: "Instrumental"
        }
    }
    // Local, conservative hints, not a claim of verified sung language.
    // No inference from artist name, country, title or alphabet alone.
    private static let kurmanjiWords: Set<String> = [
        "ez", "tu", "em", "hûn", "ew", "ji", "dilê", "dil", "heval", "jiyan",
        "roj", "şev", "welat", "xwe", "çavên", "çav", "dibêjim", "dixwazim",
        "dikim", "dibim", "dibînim", "çûm", "hatim", "herim", "bêje",
        "evîn", "evîna", "xewn", "stran", "strana", "şêrîn", "bihar", "dayik",
        "min", "te", "me", "we", "wê", "yek", "du", "sê", "çawa", "niha"
    ]
    private static let kurmanjiStrong: Set<String> = [
        "hûn", "xwe", "çavên", "dibêjim", "dixwazim", "dikim", "dibim",
        "dibînim", "bêje", "evîn", "evîna", "xewn", "strana", "dayik", "çawa"
    ]
    private static let soraniWords: Set<String> = [
        "من", "تۆ", "ئێمە", "ئێوە", "ئەوان", "ئەم", "ئەو", "لە", "بۆ", "بە",
        "دڵ", "دڵم", "دڵی", "خۆم", "خۆت", "خۆشەویستی", "خۆشەویستم",
        "ژیان", "ڕۆژ", "شەو", "هەموو", "هەر", "دەڵێم", "دەبینم",
        "دەچم", "دەگەڕێم", "دەوێت", "نەخێر", "ئازادی", "کوردستان", "گەل"
    ]
    private static let soraniStrong: Set<String> = [
        "تۆ", "ئێمە", "ئێوە", "ئەوان", "دڵم", "خۆشەویستی", "خۆشەویستم",
        "ڕۆژ", "هەموو", "دەڵێم", "دەبینم", "دەچم", "دەگەڕێم", "دەوێت"
    ]
    private static let turkishWords: Set<String> = [
        "ben", "sen", "biz", "siz", "bir", "bu", "çok", "için", "değil",
        "gibi", "beni", "seni", "bana", "sana", "benim", "senin", "bizim",
        "gözlerim", "gözlerin", "kalbim", "seviyorum", "sevdim", "sevgilim",
        "istiyorum", "biliyorum", "geliyorum", "gidiyorum", "gel", "git",
        "gece", "gün", "bugün", "yarın", "yalnız", "hayat", "dünya",
        "aşk", "aşkım", "özledim", "özlüyorum", "unutamam", "unutmadım"
    ]
    private static let turkishStrong: Set<String> = [
        "değil", "gözlerim", "gözlerin", "kalbim", "seviyorum", "sevdim",
        "sevgilim", "istiyorum", "biliyorum", "geliyorum", "gidiyorum",
        "yalnız", "yarın", "özledim", "özlüyorum", "unutamam", "unutmadım"
    ]
    private static func lexicalHints(_ text: String) -> (matches: Set<Self>, conflict: Bool) {
        let normalized = text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "I", with: "ı")
            .lowercased()
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ي", with: "ی")
        let tokens = normalized.split(whereSeparator: { !$0.isLetter })
            .map(String.init)
        let unique = Set(tokens)
        func qualifies(_ vocabulary: Set<String>, _ strong: Set<String>) -> Bool {
            let distinct = unique.intersection(vocabulary).count
            let specific = unique.intersection(strong).count
            let hits = tokens.filter { vocabulary.contains($0) }.count
            return tokens.count >= 12 && distinct >= 6 && specific >= 3
                && Double(hits) / Double(tokens.count) >= 0.22
        }
        let kurmanji = qualifies(kurmanjiWords, kurmanjiStrong)
        let sorani = qualifies(soraniWords, soraniStrong)
        let turkish = qualifies(turkishWords, turkishStrong)
        var matches: Set<Self> = []
        if kurmanji || sorani { matches.insert(.kurdish) }
        if turkish { matches.insert(.turkish) }
        // Refuse a monolingual classification for strong conflicting hints.
        let conflict = matches.count > 1
            || ((kurmanji || sorani) && unique.intersection(turkishStrong).count >= 2)
            || (turkish && (unique.intersection(kurmanjiStrong).count >= 2
                           || unique.intersection(soraniStrong).count >= 2))
        return (matches, conflict)
    }

    static func fromLyrics(_ text: String) -> Self? {
        let sample = String(text.prefix(6000))
        let hints = lexicalHints(sample)
        guard !hints.conflict else { return nil }
        if let language = hints.matches.first { return language }
        guard sample.split(whereSeparator: { $0.isWhitespace }).count >= 25,
              sample.filter({ $0.isLetter }).count >= 100 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let ranked = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
        guard let top = ranked.first, top.value >= 0.9,
              top.value - (ranked.dropFirst().first?.value ?? 0) >= 0.35 else { return nil }
        switch top.key.rawValue {
        case "tr": return .turkish
        case "ku", "kmr", "ckb": return .kurdish
        case "de": return .german
        case "en": return .english
        case "ar": return .arabic
        case "fr": return .french
        case "es": return .spanish
        default: return nil
        }
    }
}

enum HomeMusicGenre: String, CaseIterable, Codable, Identifiable, Sendable {
    case rap, pop, chill, workout, traditional, rock, jazz, classical, techno, party
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rap: "Rap"
        case .pop: "Pop"
        case .chill: "Chill"
        case .workout: "Workout"
        case .traditional: "Traditionell"
        case .rock: "Rock"
        case .jazz: "Jazz"
        case .classical: "Klassik"
        case .techno: "Techno"
        case .party: "Party"
        }
    }
    static func fromArtistTags(_ tags: [String]) -> Set<Self> {
        Set(tags.compactMap { tag in
            switch tag.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            case "rap", "hip-hop", "hip hop", "trap", "drill": return .rap
            case "pop", "indie pop", "synthpop", "k-pop", "j-pop": return .pop
            case "chillout", "ambient", "lo-fi", "downtempo": return .chill
            case "folk": return .traditional
            case "rock", "indie rock", "alternative rock", "hard rock": return .rock
            case "jazz": return .jazz
            case "classical", "opera": return .classical
            case "techno": return .techno
            default: return nil
            }
        })
    }
}

struct HomeMusicTags: Codable, Equatable, Sendable {
    var languages: Set<HomeMusicLanguage> = []
    var genres: Set<HomeMusicGenre> = []
}

struct HomeMusicFilter: Codable, Equatable, Sendable {
    var languages: Set<HomeMusicLanguage> = []
    var genres: Set<HomeMusicGenre> = []
    var isActive: Bool { !languages.isEmpty || !genres.isEmpty }
    func includes(_ tags: HomeMusicTags?) -> Bool {
        guard isActive else { return true }
        guard let tags else { return false }
        return (languages.isEmpty || !languages.isDisjoint(with: tags.languages))
            && (genres.isEmpty || !genres.isDisjoint(with: tags.genres))
    }
    var summary: String {
        (HomeMusicLanguage.allCases.filter { languages.contains($0) }.map(\.title)
            + HomeMusicGenre.allCases.filter { genres.contains($0) }.map(\.title)).joined(separator: " · ")
    }
}

/// A user edit overrides inferred evidence for the whole dimension, including
/// an explicitly empty set. No new server requests or changes to playback.
struct HomeMusicClassification: Codable, Equatable, Sendable {
    var languages: Set<HomeMusicLanguage>? = nil
    var genres: Set<HomeMusicGenre>? = nil
    func merged(with estimated: HomeMusicTags?) -> HomeMusicTags {
        HomeMusicTags(languages: languages ?? estimated?.languages ?? [],
                      genres: genres ?? estimated?.genres ?? [])
    }
}

struct HomeMusicPreferences: Codable, Equatable, Sendable {
    var filter = HomeMusicFilter()
    var overrides: [String: HomeMusicClassification] = [:]
    func tags(for id: String, estimates: [String: HomeMusicTags]) -> HomeMusicTags? {
        if let value = overrides[id] { return value.merged(with: estimates[id]) }
        return estimates[id]
    }
    static func load(_ data: Data?) -> Self {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return value
    }
}
