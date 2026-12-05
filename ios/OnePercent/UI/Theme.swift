import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// The web app's palette — warm graphite, one terracotta accent, one green for
// "you showed up" — with dark-mode counterparts. Serif headings use New York,
// the system serif, in place of the web's Newsreader.
enum Theme {
    #if os(macOS)
    // The Mac follows the system: its window and control colours, label
    // greys and separators, so the app sits in macOS like any other — light,
    // dark and accessibility contrast included. The terracotta stays as the
    // accent, which is what keeps it recognisably One Percent.
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let panel = Color(nsColor: .quaternarySystemFill)
    static let line = Color(nsColor: .separatorColor)
    static let ink = Color(nsColor: .labelColor)
    static let ink2 = Color(nsColor: .secondaryLabelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let faint = Color(nsColor: .tertiaryLabelColor)
    static let accent = dynamic(0xB8714C, 0xD08A63)
    static let accentSoft = accent.opacity(0.12)
    static let green = Color(nsColor: .systemGreen)
    static let red = Color(nsColor: .systemRed)
    static let redSoft = Color(nsColor: .systemRed).opacity(0.08)
    static let amber = Color(nsColor: .systemOrange)
    static let gold = dynamic(0x8A6B3F, 0xC9A472)
    static let rest = Color(nsColor: .tertiarySystemFill)
    static let button = accent
    static let buttonText = Color.white
    static let onStatus = Color.white
    static let breakAccent = Color(nsColor: .systemIndigo)

    #else
    static let bg = dynamic(0xEEEEEC, 0x121210, highLight: 0xF5F5F3, highDark: 0x0A0A08)
    static let card = dynamic(0xFFFFFF, 0x1D1C19, highLight: 0xFFFFFF, highDark: 0x161512)
    static let panel = dynamic(0xF6F3ED, 0x272520, highLight: 0xF2EEE6, highDark: 0x22201B)
    static let line = dynamic(0xE2DED5, 0x35332D, highLight: 0xB8B3A8, highDark: 0x57544C)
    static let ink = dynamic(0x1B1A17, 0xF2EFE8, highLight: 0x000000, highDark: 0xFFFFFF)
    static let ink2 = dynamic(0x57534B, 0xC8C3B9, highLight: 0x2E2C27, highDark: 0xE8E4DB)
    static let muted = dynamic(0x635F57, 0xA6A197, highLight: 0x3D3A34, highDark: 0xD2CDC3)
    static let faint = dynamic(0x6D6960, 0x979288, highLight: 0x4A4740, highDark: 0xBDB8AE)
    static let accent = dynamic(0x9A5430, 0xDC976F, highLight: 0x7A3D1E, highDark: 0xF0AE86)
    static let accentSoft = dynamic(0xFBF4EE, 0x33261E)
    static let green = dynamic(0x1E7A50, 0x42C48C, highLight: 0x145E3C, highDark: 0x5EE0A8)
    static let red = dynamic(0xB53A21, 0xEA755B, highLight: 0x912812, highDark: 0xFF937A)
    static let redSoft = dynamic(0xFCF8F7, 0x2E1E1A)
    static let amber = dynamic(0x8E5F06, 0xF0BC55, highLight: 0x6E4802, highDark: 0xFFD275)
    static let gold = dynamic(0x7C5E33, 0xD4AF7A, highLight: 0x5C4320, highDark: 0xEAC896)
    static let rest = dynamic(0xE0DCD3, 0x3A3832, highLight: 0xC6C1B6, highDark: 0x524F47)
    static let button = dynamic(0x1B1A17, 0xF2EFE8)
    static let buttonText = dynamic(0xFFFFFF, 0x1B1A17)
    /// High-contrast foreground on green/amber status fills.
    static let onStatus = dynamic(0xFFFFFF, 0x121210)
    static let breakAccent = dynamic(0x4A59B0, 0x96A3E6, highLight: 0x36438F, highDark: 0xB5BFF5)
    #endif

    /// The "Paused" badge — muted violet, with a dark-mode pair.
    static let pausedInk = dynamic(0x5B4B86, 0xB8ABDF)
    static let pausedBg = dynamic(0xEFEAF7, 0x2B2539)

    struct HabitSwatch: Identifiable, Equatable {
        let id: String
        let name: String
        let hex: UInt32
        var color: Color { Color(hex: hex) }
    }

    /// Curated muted editorial palette. The first six match the original
    /// deterministic web palette so habits without a custom colour stay unchanged.
    static let habitSwatches: [HabitSwatch] = [
        HabitSwatch(id: "slate", name: "Slate", hex: 0x5B7F95),
        HabitSwatch(id: "taupe", name: "Taupe", hex: 0x8B6E4E),
        HabitSwatch(id: "sage", name: "Sage", hex: 0x6B8F71),
        HabitSwatch(id: "plum", name: "Plum", hex: 0x9B7EA4),
        HabitSwatch(id: "terracotta", name: "Terracotta", hex: 0xC2855A),
        HabitSwatch(id: "teal", name: "Teal", hex: 0x7A9EA0),
        HabitSwatch(id: "indigo", name: "Indigo", hex: 0x5C6BC0),
        HabitSwatch(id: "rose", name: "Rose", hex: 0xA86B74),
    ]

    /// Deterministic per-habit accent — the same id always gets the same colour.
    static let habitPalette: [Color] = habitSwatches.prefix(6).map(\.color)

    static func swatch(for key: String?) -> HabitSwatch? {
        guard let key else { return nil }
        return habitSwatches.first { $0.id == key }
    }

    /// The colour key this habit uses automatically if no custom swatch is picked.
    static func defaultSwatch(for h: Habit) -> HabitSwatch {
        if h.kind == "break" { return habitSwatches[6] }
        var hash: Int32 = 0
        for u in h.uid.utf16 { hash = (hash &<< 5) &- hash &+ Int32(u) }
        return habitSwatches[Int(abs(Int64(hash)) % 6)]
    }

    /// Picks the first curated build swatch not already used by any live habit,
    /// avoiding colour collisions when adding a new habit.
    static func nextUnusedSwatch(avoiding live: [Habit]) -> String {
        let used = Set(live.map { h in h.accentColor ?? defaultSwatch(for: h).id })
        let candidates = habitSwatches.filter { $0.id != "indigo" }
        return (candidates.first { !used.contains($0.id) } ?? candidates[live.count % candidates.count]).id
    }

    static func accent(for h: Habit) -> Color {
        if let custom = swatch(for: h.accentColor) { return custom.color }
        if h.kind == "break" { return breakAccent }
        return defaultSwatch(for: h).color
    }

    // Nonisolated on purpose: SwiftUI resolves dynamic colours on its render
    // thread, and a main-actor closure there traps at runtime.
    nonisolated private static func dynamic(_ light: UInt32, _ dark: UInt32, highLight: UInt32? = nil, highDark: UInt32? = nil) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return UIColor(hex: high ? (highDark ?? dark) : dark)
            }
            return UIColor(hex: high ? (highLight ?? light) : light)
        })
        #else
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) })
        #endif
    }
}

#if os(iOS)
typealias PlatformColor = UIColor
#else
typealias PlatformColor = NSColor
#endif

extension Color {
    nonisolated init(hex: UInt32) {
        #if os(iOS)
        self.init(uiColor: UIColor(hex: hex))
        #else
        self.init(nsColor: NSColor(hex: hex))
        #endif
    }
}

extension PlatformColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }
}

extension Font {
    /// Dynamic Type on iPhone (mapped to Apple's semantic text styles so every
    /// screen scales with the user's preferred text size); compact fixed scale
    /// on macOS.
    static func ui(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        #if os(macOS)
        .system(size: (size * 0.88).rounded(), weight: weight, design: design)
        #else
        .system(Self.textStyle(for: size), design: design, weight: weight)
        #endif
    }

    #if os(iOS)
    private static func textStyle(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<11: return .caption2
        case 11..<12.5: return .caption
        case 12.5..<13.5: return .footnote
        case 13.5..<15.5: return .subheadline
        case 15.5..<17.5: return .body
        case 17.5..<20.5: return .title3
        case 20.5..<24.5: return .title2
        case 24.5..<31: return .title
        default: return .largeTitle
        }
    }
    #endif

    /// Headings in New York on the iPhone, as on the web. The Mac uses the
    /// system face throughout, as Mac apps do.
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        #if os(macOS)
        let f = italic ? Font.ui(size) : Font.ui(size, weight: .semibold)
        #else
        let f = Font.ui(size, design: .serif)
        #endif
        return italic ? f.italic() : f
    }

    /// The small uppercase tracking labels the web app uses everywhere.
    static let eyebrow = Font.ui(11, weight: .semibold)
}

/// Small label text: tracked capitals on the iPhone, as on the web; plain
/// sentence case on the Mac, which doesn't shout its section labels.
func caps(_ s: String) -> String {
    #if os(macOS)
    s
    #else
    s.uppercased()
    #endif
}

extension View {
    /// Letter-spacing for `caps` text — the Mac's sentence case doesn't want it.
    @ViewBuilder func capsTracking(_ t: CGFloat) -> some View {
        #if os(macOS)
        self
        #else
        tracking(t)
        #endif
    }
}

struct Eyebrow: View {
    let text: String
    var color: Color = Theme.faint

    init(_ text: String, color: Color = Theme.faint) {
        self.text = text
        self.color = color
    }

    var body: some View {
        #if os(macOS)
        // Mac section headers are sentence case, not tracked capitals.
        Text(text).font(.ui(13, weight: .semibold)).foregroundStyle(color == Theme.faint ? Theme.ink2 : color)
            .accessibilityAddTraits(.isHeader)
        #else
        Text(text.uppercased()).font(.eyebrow).tracking(1.6).foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
        #endif
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        // A grouped box, as in System Settings: a hairline, no floating shadow.
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        #else
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 15, y: 8)
        #endif
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

/// The primary black button — on the Mac, an accent-filled control at Mac size.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .font(.ui(14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
        #else
        configuration.label
            .font(.ui(15, weight: .semibold))
            .foregroundStyle(Theme.buttonText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.button.opacity(configuration.isPressed ? 0.85 : 1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        #endif
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .font(.ui(14, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Theme.rest.opacity(configuration.isPressed ? 1.5 : 1), in: Capsule())
        #else
        configuration.label
            .font(.ui(15, weight: .medium))
            .foregroundStyle(Theme.ink2)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
        #endif
    }
}

struct LinkButtonStyle: ButtonStyle {
    var color: Color = Theme.muted

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(13))
            #if os(iOS)
            .underline()
            #endif
            .foregroundStyle(color)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
