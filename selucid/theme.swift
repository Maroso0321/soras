import AppKit
import SwiftUI

// MARK: - Light / dark for the whole app, Moonlight's screens included

/// Picked on the first screen only (Moonlight's own setting and menu for it are gone). Kept where Moonlight
/// keeps its own ("theme": 0 follow the system, 1 light, 2 dark), which Moonlight applies at launch too.
///
/// Selucid's screens were drawn white on dark; light mode is the same drawing turned over: what was white is
/// black (`Color.ink`), what was black is white (`Color.paper`), the grey behind everything light
/// (`Color.selucidGrey`). The colours are dynamic, so each view follows its window's appearance.
final class Look: ObservableObject {
    static let shared = Look()

    enum Choice: Int, CaseIterable, Identifiable {
        case system = 0, light = 1, dark = 2
        var id: Int { rawValue }
        var name: String {
            switch self {
            case .system: return T("시스템 설정 따르기")
            case .light: return T("라이트 모드")
            case .dark: return T("다크 모드")
            }
        }
        var short: String {
            switch self {
            case .system: return T("시스템")
            case .light: return T("라이트")
            case .dark: return T("다크")
            }
        }
        var symbol: String {
            switch self {
            case .system: return "circle.lefthalf.filled"
            case .light: return "sun.max.fill"
            case .dark: return "moon.fill"
            }
        }
    }

    static let key = "theme"

    @Published private(set) var choice: Choice
    /// What is shown right now (for "follow the system": what the Mac is in)
    @Published private(set) var dark = true
    private var watch: NSKeyValueObservation?

    private init() {
        choice = Choice(rawValue: UserDefaults.standard.integer(forKey: Self.key)) ?? .system
    }

    /// Once the app has launched
    func start() {
        apply()
        watch = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.update() }
        }
    }

    func pick(_ c: Choice) {
        guard c != choice else { return }
        choice = c
        UserDefaults.standard.set(c.rawValue, forKey: Self.key)
        apply()
    }

    private func apply() {
        switch choice {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        update()
    }

    private func update() {
        let d = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if d != dark { dark = d }
    }
}

extension NSAppearance {
    var selucidDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSColor {
    /// White in dark mode, black in light mode
    static let selucidInk = NSColor(name: "selucidInk") { $0.selucidDark ? .white : .black }
    /// Black in dark mode, white in light mode
    static let selucidPaper = NSColor(name: "selucidPaper") { $0.selucidDark ? .black : .white }
    /// The grey behind everything, and the same grey turned over
    static let selucidGrey = NSColor(name: "selucidGrey") {
        $0.selucidDark ? NSColor(red: 0.135, green: 0.135, blue: 0.145, alpha: 1)
                       : NSColor(red: 0.88, green: 0.88, blue: 0.89, alpha: 1)
    }
}

extension Color {
    /// What was white on Selucid's dark screens: black in light mode
    static let ink = Color(nsColor: .selucidInk)
    /// What was black (dark insets, wells): white in light mode
    static let paper = Color(nsColor: .selucidPaper)
}

// MARK: - The picker on the first screen (top right, beside the language)

struct LookPicker: View {
    @ObservedObject private var look = Look.shared
    @ObservedObject private var language = Lang.shared
    @State private var over = false

    var body: some View {
        Menu {
            Picker("", selection: Binding(get: { look.choice }, set: { look.pick($0) })) {
                ForEach(Look.Choice.allCases) { c in
                    Label(c.name, systemImage: c.symbol).tag(c)
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: look.choice.symbol).font(.system(size: 11, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(look.choice.short).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).opacity(0.7)
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(Color.ink.opacity(over ? 0.18 : 0.09)))
            .overlay(Capsule().stroke(Color.ink.opacity(0.10), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { over = $0 }
        .help(T("화면 모드"))
        .accessibilityLabel(T("화면 모드"))
    }
}
