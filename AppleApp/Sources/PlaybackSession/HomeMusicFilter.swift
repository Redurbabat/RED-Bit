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
    // Only supported classifier results. Kurdish and instrumental require
    // explicit assignment; script or missing lyrics are not language evidence.
    static func fromLyrics(_ text: String) -> Self? {
        let sample = String(text.prefix(6000))
        guard sample.split(whereSeparator: { $0.isWhitespace }).count >= 25,
              sample.filter({ $0.isLetter }).count >= 100 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let ranked = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
        guard let top = ranked.first, top.value >= 0.9,
              top.value - (ranked.dropFirst().first?.value ?? 0) >= 0.35 else { return nil }
        switch top.key.rawValue {
        case "tr": return .turkish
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
