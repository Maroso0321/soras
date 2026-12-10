import AppKit
import SwiftUI

// MARK: - The app's language: one setting for all of Selucid, Moonlight's side included

/// Selucid's texts are written in Korean in the code; `T("…")` gives the text in the language picked
/// (each other language has its table, keyed by the Korean text: lang_en.swift, lang_ja.swift, …).
///
/// The choice is kept where Moonlight keeps its own ("appLanguage": "System" / "English" / "한국어" / …),
/// and Moonlight's language manager says which language that is (also for "follow the system"), so
/// Moonlight's pages and Selucid's always show the same one. It is picked on the first screen only.
final class Lang: ObservableObject {
    static let shared = Lang()

    enum Choice: String, CaseIterable, Identifiable {
        case system, english, korean, chineseSimplified, chineseTraditional, japanese, german, spanish
        var id: String { rawValue }
        /// The value Moonlight keeps under "appLanguage" (each language's own name)
        var stored: String {
            switch self {
            case .system: return "System"
            case .english: return "English"
            case .korean: return "한국어"   // lang: keep (the language's own name)
            case .chineseSimplified: return "简体中文"
            case .chineseTraditional: return "繁體中文"
            case .japanese: return "日本語"
            case .german: return "Deutsch"
            case .spanish: return "Español"
            }
        }
        var code: String? {
            switch self {
            case .system: return nil
            case .english: return "en"
            case .korean: return "ko"
            case .chineseSimplified: return "zh-Hans"
            case .chineseTraditional: return "zh-Hant"
            case .japanese: return "ja"
            case .german: return "de"
            case .spanish: return "es"
            }
        }
        /// How it is listed: each language in its own words
        var name: String { self == .system ? T("시스템 설정 따르기") : stored }
        /// Checked with care (English, Korean); the others may still have mistakes
        static let reviewed: [Choice] = [.english, .korean]
        static let unreviewed: [Choice] = [.chineseSimplified, .chineseTraditional, .japanese, .german, .spanish]
        static func of(code: String) -> Choice { allCases.first { $0.code == code } ?? .english }
    }

    static let key = "appLanguage"
    /// Posted after the language changed and every text is to be shown again
    static let changed = Notification.Name("selucid.languageChanged")

    @Published private(set) var choice: Choice
    /// The language the texts are shown in: "ko", "en", "ja", … (for "follow the system": the one it is)
    @Published private(set) var code: String
    /// Shown in anything but Korean (texts are mostly longer than the Korean)
    var english: Bool { code != "ko" }

    private init() {
        let c = Self.read()
        choice = c
        code = Self.code(of: c)
        // (Moonlight posts this when its language manager has taken up a change)
        NotificationCenter.default.addObserver(forName: .init("LanguageChanged"), object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    private static func read() -> Choice {
        let stored = UserDefaults.standard.string(forKey: key)
        return Choice.allCases.first { $0.stored == stored } ?? .system
    }

    /// Moonlight's language manager (in the app this library is loaded into; absent only in odd test copies)
    private static var manager: NSObject? {
        guard let cls = NSClassFromString("LanguageManager") as? NSObject.Type else { return nil }
        return cls.perform(NSSelectorFromString("shared"))?.takeUnretainedValue() as? NSObject
    }

    /// The language the Mac asks for, as Moonlight's manager reads it ("follow the system")
    static var systemCode: String {
        if let c = manager?.perform(NSSelectorFromString("systemCodeForSelucid"))?.takeUnretainedValue() as? String { return c }
        let first = (Locale.preferredLanguages.first ?? "en").lowercased()
        return first.hasPrefix("ko") ? "ko" : "en"
    }

    private static func code(of c: Choice) -> String { c.code ?? systemCode }

    func pick(_ c: Choice) {
        guard c != choice || UserDefaults.standard.string(forKey: Self.key) != c.stored else { return }
        UserDefaults.standard.set(c.stored, forKey: Self.key)
        // Moonlight's language manager reads the same key: it is told to take it up (it posts "LanguageChanged",
        // which reloads this too)
        Self.manager?.perform(NSSelectorFromString("applyAppLanguage"))
        reload()
    }

    private func reload() {
        let c = Self.read()
        let k = Self.code(of: c)
        guard c != choice || k != code else { return }
        choice = c
        code = k
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

/// The tables of the languages other than Korean, by code
private let texts: [String: [String: String]] = [
    "en": enTexts, "zh-Hans": zhHansTexts, "zh-Hant": zhHantTexts, "ja": jaTexts, "de": deTexts, "es": esTexts,
]

/// A text of Selucid's in the language picked. The Korean text is the key (a text a table lacks: English).
func T(_ ko: String) -> String {
    let code = Lang.shared.code
    guard code != "ko" else { return ko }
    return texts[code]?[ko] ?? enTexts[ko] ?? ko
}

/// The same with values put in: `T("변경 %@개", "\(n)")`
func T(_ ko: String, _ args: CVarArg...) -> String {
    String(format: T(ko), arguments: args)
}

/// On the root view of each window: everything under it is drawn again when the language changes
struct FollowsLanguage: ViewModifier {
    @ObservedObject private var lang = Lang.shared
    func body(content: Content) -> some View {
        content.id(lang.code)
    }
}

extension View {
    func followsLanguage() -> some View { modifier(FollowsLanguage()) }
}

// MARK: - The picker on the first screen (top right)

struct LanguagePicker: View {
    @ObservedObject private var lang = Lang.shared
    @State private var over = false

    var body: some View {
        Menu {
            // (pickers inside the menu: the one picked gets the menu's own check mark)
            picker([.system])
            Divider()
            picker(Lang.Choice.reviewed)
            Divider()
            // the ones not checked by a person who speaks them: said so above them
            Section(T("아래 언어는 검수가 완전하지 않아 번역 오류가 있을 수 있습니다")) {
                picker(Lang.Choice.unreviewed)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe").font(.system(size: 11, weight: .semibold))
                Text(lang.choice == .system ? T("시스템") : lang.choice.name).font(.system(size: 12, weight: .medium))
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
        .help("Language")
        .accessibilityLabel("Language")
    }

    private func picker(_ choices: [Lang.Choice]) -> some View {
        Picker("", selection: Binding(get: { lang.choice }, set: { lang.pick($0) })) {
            ForEach(choices) { c in Text(label(c)).tag(c) }
        }
        .pickerStyle(.inline).labelsHidden()
    }

    private func label(_ c: Lang.Choice) -> String {
        c == .system ? T("시스템 설정 따르기 (%@)", Lang.Choice.of(code: Lang.systemCode).stored) : c.name
    }
}
