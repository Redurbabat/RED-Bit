import SwiftUI

/// Die vom Nutzer gewählte Akzentfarbe der App.
///
/// `.system` lässt das Systemblau stehen. Alle anderen Fälle setzen über
/// `AppAccentTint` den Tint der ganzen Oberfläche (Tab-Leiste, Schalter,
/// Knöpfe) und liefern dieselbe Farbe über `Color.appAccent` an Stellen,
/// die ausdrücklich eine `Color` brauchen.
enum AppAccent: String, CaseIterable, Identifiable {
    case system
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

    var color: Color {
        switch self {
        case .system: .accentColor
        // Bordeaux ist dunkel; auf schwarzem Grund braucht es etwas Helligkeit,
        // sonst verschwinden Symbole in der Tab-Leiste.
        case .bordeaux: Color(red: 0.66, green: 0.13, blue: 0.24)
        case .red: Color(red: 0.92, green: 0.20, blue: 0.24)
        case .coral: Color(red: 1.00, green: 0.45, blue: 0.40)
        case .orange: Color(red: 1.00, green: 0.58, blue: 0.10)
        case .gold: Color(red: 0.86, green: 0.68, blue: 0.24)
        case .green: Color(red: 0.20, green: 0.74, blue: 0.38)
        case .mint: Color(red: 0.30, green: 0.82, blue: 0.72)
        case .teal: Color(red: 0.10, green: 0.56, blue: 0.62)
        case .blue: Color(red: 0.16, green: 0.48, blue: 1.00)
        case .indigo: Color(red: 0.36, green: 0.36, blue: 0.90)
        case .purple: Color(red: 0.62, green: 0.34, blue: 0.92)
        case .pink: Color(red: 1.00, green: 0.30, blue: 0.56)
        case .graphite: Color(red: 0.56, green: 0.58, blue: 0.62)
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

/// Setzt den gewählten Akzent als Tint. Bei `.system` bleibt der Tint unverändert.
struct AppAccentTint: ViewModifier {
    @AppStorage(AppAccent.storageKey) private var raw = AppAccent.system.rawValue

    func body(content: Content) -> some View {
        let accent = AppAccent(rawValue: raw) ?? .system
        if accent == .system {
            content
        } else {
            content.tint(accent.color)
        }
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
                                .fill(accent == .system ? Color.accentColor : accent.color)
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
