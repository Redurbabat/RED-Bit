import SwiftUI

/// Die vom Nutzer gewählte Akzentfarbe der App.
///
/// `.system` lässt das Systemblau stehen. Alle anderen Fälle setzen über
/// `AppAccentTint` den Tint der ganzen Oberfläche (Tab-Leiste, Schalter,
/// Knöpfe) und liefern dieselbe Farbe über `Color.appAccent` an Stellen,
/// die ausdrücklich eine `Color` brauchen.
enum AppAccent: String, CaseIterable, Identifiable {
    case system
    /// Folgt dem Cover des laufenden Songs.
    case cover
    case bordeaux
    case red
    case coral
    case orange
    case gold
    case green
    case mint
    case teal
    case blue
    case indigo
    case purple
    case pink
    case graphite

    static let storageKey = "red.appAccent"

    var id: String { rawValue }

    /// Deutscher Name; die Schlüssel stehen im String-Katalog.
    var title: LocalizedStringKey {
        switch self {
        case .system: "Standard"
        case .cover: "Aus dem Cover"
        case .bordeaux: "Bordeaux"
        case .red: "Rot"
        case .coral: "Koralle"
        case .orange: "Orange"
        case .gold: "Gold"
        case .green: "Grün"
        case .mint: "Mint"
        case .teal: "Petrol"
        case .blue: "Blau"
        case .indigo: "Indigo"
        case .purple: "Lila"
        case .pink: "Pink"
        case .graphite: "Graphit"
        }
    }

    /// Feste Farbwerte; `nil` bei Standard und Cover.
    var rgb: (Double, Double, Double)? {
        switch self {
        case .system, .cover: nil
        // Bordeaux ist dunkel; auf schwarzem Grund braucht es etwas Helligkeit,
        // sonst verschwinden Symbole in der Tab-Leiste.
        case .bordeaux: (0.66, 0.13, 0.24)
        case .red: (0.92, 0.20, 0.24)
        case .coral: (1.00, 0.45, 0.40)
        case .orange: (1.00, 0.58, 0.10)
        case .gold: (0.86, 0.68, 0.24)
        case .green: (0.20, 0.74, 0.38)
        case .mint: (0.30, 0.82, 0.72)
        case .teal: (0.10, 0.56, 0.62)
        case .blue: (0.16, 0.48, 1.00)
        case .indigo: (0.36, 0.36, 0.90)
        case .purple: (0.62, 0.34, 0.92)
        case .pink: (1.00, 0.30, 0.56)
        case .graphite: (0.56, 0.58, 0.62)
        }
    }

    var color: Color {
        if let c = rgb { return Color(red: c.0, green: c.1, blue: c.2) }
        if self == .cover, let cover = AppAccentStore.shared.coverColor { return cover }
        return .accentColor
    }

    /// Farbe für das Farbfeld in der Auswahl.
    var swatch: AnyShapeStyle {
        switch self {
        case .system: AnyShapeStyle(Color.accentColor)
        case .cover: AnyShapeStyle(AngularGradient(
            colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
        default: AnyShapeStyle(color)
        }
    }

    static var current: AppAccent {
        AppAccent(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system
    }
}

extension Color {
    /// Akzentfarbe nach Nutzerwahl, für Stellen, die eine `Color` brauchen.
    static var appAccent: Color { AppAccent.current.color }
}

/// Hält die Coverfarbe für den Modus „Aus dem Cover“. Die Wurzelansicht
/// setzt sie, sobald der laufende Song wechselt.
@Observable
final class AppAccentStore {
    static let shared = AppAccentStore()
    var coverColor: Color?
}

/// Setzt den gewählten Akzent als Tint. Bei `.system` bleibt der Tint unverändert.
struct AppAccentTint: ViewModifier {
    @AppStorage(AppAccent.storageKey) private var raw = AppAccent.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let store = AppAccentStore.shared

    func body(content: Content) -> some View {
        let accent = AppAccent(rawValue: raw) ?? .system
        // Immer derselbe Modifikator mit optionaler Farbe: Ein Wechsel zwischen
        // „mit“ und „ohne Tint“ per if/else würde die ganze App neu aufbauen
        // und dabei Navigation und Scrollpositionen verlieren.
        let tint: Color? = switch accent {
        case .system: nil
        case .cover: store.coverColor
        default: accent.color
        }
        content
            .tint(tint)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: store.coverColor)
    }
}

/// Farbauswahl in den Einstellungen: eine Reihe runder Farbfelder.
struct AppAccentPicker: View {
    @AppStorage(AppAccent.storageKey) private var raw = AppAccent.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [GridItem(.adaptive(minimum: 36, maximum: 44), spacing: 10)]

    var body: some View {
        let selected = AppAccent(rawValue: raw) ?? .system
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(AppAccent.allCases) { accent in
                    Button {
                        Haptics.play(.select)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
                            raw = accent.rawValue
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(accent.swatch)
                                .frame(width: 30, height: 30)
                            if accent == selected {
                                Circle()
                                    .strokeBorder(Color.primary, lineWidth: 2)
                                    .frame(width: 38, height: 38)
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(accent.title))
                    .accessibilityAddTraits(accent == selected ? .isSelected : [])
                }
            }
            Text(selected.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
