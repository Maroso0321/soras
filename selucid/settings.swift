// Selucid: every setting of the phone app (Soras), shown and changed from the Mac.
//
// The gear button of the pill opens it. Selucid knows no setting by itself: it asks the phone,
// which answers with its settings screen as it is right now (RemoteSettings.java): categories,
// titles, texts, choices, values, what can be changed. Each change is sent to the phone, which
// works it out on a scratch copy and answers with the whole screen again (so settings that
// depend on each other stay right). Nothing is saved until the button at the bottom is pressed.

import AppKit
import SwiftUI

// MARK: - Model

struct PhoneSetting: Identifiable, Equatable {
    enum Kind: String { case check, list, seek, edit, info, link, action, phone }
    var id: String
    var kind = Kind.info
    var title = "", summary = ""
    var enabled = true, dirty = false
    var lock = ""                      // why it cannot be changed from here ("" = it can)
    var on = false                     // check
    var text = ""                      // list: chosen value; edit: the text
    var number = 0                     // seek
    var entries: [String] = [], values: [String] = []
    var min = 0, max = 100, step = 1, divisor = 1, suffix = ""
    var url = ""
    var custom = ""                    // list whose "custom" choice means typing a value: "res" / "fps"
    var under = ""                     // shown inside the card of this switch (the one that brings it out)

    init?(_ j: [String: Any]) {
        guard let k = j["k"] as? String, let t = j["t"] as? String, let kind = Kind(rawValue: t) else { return nil }
        id = k; self.kind = kind
        title = j["title"] as? String ?? ""
        summary = j["sum"] as? String ?? ""
        enabled = j["en"] as? Bool ?? true
        dirty = j["dirty"] as? Bool ?? false
        lock = j["lock"] as? String ?? ""
        under = j["under"] as? String ?? ""
        switch kind {
        case .check: on = j["v"] as? Bool ?? false
        case .list:
            text = j["v"] as? String ?? ""
            entries = j["e"] as? [String] ?? []
            values = j["ev"] as? [String] ?? []
            custom = j["custom"] as? String ?? ""
        case .edit: text = j["v"] as? String ?? ""
        case .seek:
            number = j["v"] as? Int ?? 0
            min = j["min"] as? Int ?? 0; max = j["max"] as? Int ?? 100
            step = Swift.max(j["step"] as? Int ?? 1, 1); divisor = Swift.max(j["div"] as? Int ?? 1, 1)
            suffix = j["suffix"] as? String ?? ""
            if max <= min { max = min + 1 }
        case .link: url = j["url"] as? String ?? ""
        default: break
        }
    }

    /// Name of the chosen list entry
    var entryName: String {
        if let i = values.firstIndex(of: text), i < entries.count { return entries[i] }
        return text
    }
    func seekText(_ v: Int) -> String {
        let n = divisor != 1 ? String(format: "%.1f", Double(v) / Double(divisor)) : "\(v)"
        return suffix.isEmpty ? n : n + (suffix.count > 1 ? " " : "") + suffix
    }
    /// The small text under the title. Lists say what is chosen in their control, so a text that only repeats it is left out.
    var subtitle: String {
        if !lock.isEmpty { return lock }
        if kind == .list && summary == entryName { return "" }
        return summary
    }
    /// About how tall its row is in a column that wide, with all of its text shown
    /// (used to fill the columns evenly; the real height is whatever the row turns out to be)
    func rowHeight(width: CGFloat) -> CGFloat {
        let inner = width - 20
        if kind == .info { return 14 + TextMeasure.height(summary, 11.5, .regular, inner - 24) + 6 }
        let control: CGFloat            // what the control takes of the title's line
        switch kind {
        case .check: control = 40
        case .list: control = Swift.min(SettingRow.pickerWidth, TextMeasure.width(entryName, 11, .regular) + 38)
        case .edit: control = 96
        case .seek: control = TextMeasure.width(seekText(max), 12, .medium) + 2
        case .link: control = 92
        case .action: control = 60
        default: control = 82
        }
        let titleRoom = inner - control - 8 - (dirty ? 12 : 0) - (lock.isEmpty ? 0 : 15)
        var top = TextMeasure.height(title, 12.5, .medium, titleRoom)
        var h: CGFloat = 14
        if kind == .check {
            // the switch is narrow, so the text stays beside it
            if !subtitle.isEmpty { top += 2 + TextMeasure.height(subtitle, 10.5, .regular, inner - control - 8) }
            h += Swift.max(top, 18)
        } else {
            // the text goes under the control and gets the whole width
            h += Swift.max(top, 22)
            if !subtitle.isEmpty { h += 3 + TextMeasure.height(subtitle, 10.5, .regular, inner) }
        }
        if kind == .seek { h += 7 + 22 }
        return h + 6
    }
}

/// How much room a text takes in the system font (AppKit's answer; SwiftUI wraps the same way)
enum TextMeasure {
    nonisolated(unsafe) private static var cache: [String: CGSize] = [:]

    private static func size(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ width: CGFloat) -> CGSize {
        let w = width == .greatestFiniteMagnitude ? width : Swift.max(width.rounded(.down), 40)
        let key = "\(size)|\(weight.rawValue)|\(w == .greatestFiniteMagnitude ? -1 : Int(w))|\(text)"
        if let s = cache[key] { return s }
        let r = (text as NSString).boundingRect(
            with: CGSize(width: w, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
        let s = CGSize(width: ceil(r.width), height: ceil(r.height))
        if cache.count > 6000 { cache.removeAll() }
        cache[key] = s
        return s
    }
    static func height(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ width: CGFloat) -> CGFloat {
        self.size(text, size, weight, width).height
    }
    static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        self.size(text, size, weight, .greatestFiniteMagnitude).width
    }
}

struct PhoneCategory: Identifiable, Equatable {
    var id: String
    var title: String
    var items: [PhoneSetting]
    var dirty: Bool { items.contains { $0.dirty } }

    var symbol: String {
        switch id {
        case "category_moon_settings": return "laptopcomputer"
        case "category_video_settings": return "display"
        case "category_gamepad_settings": return "gamecontroller"
        case "category_input_settings": return "keyboard"
        case "category_ui_settings": return "rectangle.on.rectangle"
        case "category_onscreen_controls": return "dpad"
        case "category_special_key_layout": return "command"
        case "category_virtual_trackpad_settings": return "hand.point.up.left"
        case "category_perf_monitor_settings": return "speedometer"
        case "category_advanced_settings": return "wrench.and.screwdriver"
        case "category_settings_misc": return "ellipsis.circle"
        case "category_audio_settings": return "speaker.wave.2"
        case "category_host_settings": return "desktopcomputer"
        case "category_general_settings": return "gearshape"
        default:
            if title.contains("오디오") || title.lowercased().contains("audio") { return "speaker.wave.2" }   // lang: keep (the phone's own section names)
            if title.contains("호스트") || title.lowercased().contains("host") { return "desktopcomputer" }   // lang: keep (the phone's own section names)
            if id.contains("language") { return "globe" }
            return "gearshape"
        }
    }
    /// The colour of its icon's tile, as in System Settings
    var tint: Color {
        switch id {
        case "category_moon_settings", "category_video_settings": return Color(red: 0.0, green: 0.48, blue: 1.0)
        case "category_gamepad_settings": return Color(red: 0.35, green: 0.34, blue: 0.84)
        case "category_ui_settings": return Color(red: 0.11, green: 0.11, blue: 0.12)
        case "category_onscreen_controls": return Color(red: 1.0, green: 0.58, blue: 0.0)
        case "category_virtual_trackpad_settings": return Color(red: 0.2, green: 0.67, blue: 0.86)
        case "category_perf_monitor_settings": return Color(red: 0.2, green: 0.78, blue: 0.35)
        case "category_input_settings", "category_special_key_layout", "category_advanced_settings",
             "category_settings_misc": return Color(red: 0.56, green: 0.56, blue: 0.58)
        default:
            if symbol == "speaker.wave.2" { return Color(red: 1.0, green: 0.22, blue: 0.37) }
            if symbol == "desktopcomputer" || symbol == "globe" { return Color(red: 0.0, green: 0.48, blue: 1.0) }
            return Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }
    /// What the user should know about the whole category when looking at it from the Mac
    var note: String {
        switch id {
        case "category_perf_monitor_settings":
            return T("휴대폰 화면에 뜨는 통계입니다. Mac 화면의 상태 표시와는 따로 움직입니다.")
        case "category_onscreen_controls", "category_special_key_layout", "category_virtual_trackpad_settings":
            return T("휴대폰 화면을 직접 터치해서 조작할 때 쓰는 설정입니다.")
        default: return ""
        }
    }
}

/// The line at the bottom left of the settings: what just happened
struct SettingsNote: Equatable {
    var text: String
    var bad: Bool
}

final class PhoneSettingsModel: ObservableObject {
    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var cats: [PhoneCategory] = []
    @Published var selected = ""
    @Published private(set) var dirtyCount = 0
    @Published private(set) var needsRestart = false
    @Published private(set) var streaming = false
    /// "apply" was sent and the phone has not answered yet
    @Published private(set) var saving = false
    @Published private(set) var note: SettingsNote?

    /// Sends a request to the phone. False = there is no link to the phone.
    var send: ([String: Any]) -> Bool = { _ in false }
    /// (settings saved, the stream is being restarted for them)
    var onApplied: (Int, Bool) -> Void = { _, _ in }

    private var timeout: DispatchWorkItem?
    private var noteClear: DispatchWorkItem?
    private var applying = 0
    private var isOpen = false

    var category: PhoneCategory? { cats.first { $0.id == selected } ?? cats.first }

    init() {
        // the app's language was changed while the settings are open: the phone builds them again in it
        NotificationCenter.default.addObserver(forName: Lang.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.ask(["op": "open"])
        }
    }

    // MARK: requests

    func open() {
        isOpen = true
        note = nil
        if cats.isEmpty { phase = .loading }
        ask(["op": "open"])
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        timeout?.cancel(); timeout = nil
        saving = false
        _ = send(["op": "close"])
    }

    func retry() { phase = .loading; ask(["op": "open"]) }

    func set(_ item: PhoneSetting, on: Bool) {
        change(item.id) { $0.on = on }
        ask(["op": "set", "key": item.id, "value": on])
    }
    func set(_ item: PhoneSetting, text: String) {
        change(item.id) { $0.text = text }
        ask(["op": "set", "key": item.id, "value": text])
    }
    func set(_ item: PhoneSetting, number: Int) {
        let v = Swift.min(Swift.max(Int((Double(number) / Double(item.step)).rounded()) * item.step, item.min), item.max)
        change(item.id) { $0.number = v }
        ask(["op": "set", "key": item.id, "value": v])
    }
    /// A typed resolution / frame rate for the two Mac lists
    func set(_ item: PhoneSetting, custom: String) { ask(["op": "set", "key": item.id, "custom": custom]) }
    func action(_ item: PhoneSetting) { ask(["op": "action", "key": item.id]) }
    func revert() { ask(["op": "revert"]) }

    func apply() {
        guard dirtyCount > 0, !saving else { return }
        saving = true
        applying = dirtyCount
        ask(["op": "apply"])
    }

    /// Shown at once; the phone's answer replaces it a moment later
    private func change(_ id: String, _ body: (inout PhoneSetting) -> Void) {
        for c in cats.indices {
            if let i = cats[c].items.firstIndex(where: { $0.id == id }) { body(&cats[c].items[i]); return }
        }
    }

    /// The failure of a phone that is not plugged in (the panel then also says what to do, and where the app is)
    static var notLinked: String { T("스마트폰이 USB로 연결되어 있지 않습니다") }

    private func ask(_ request: [String: Any]) {
        // the phone builds its settings screen in this app's language (not its own)
        var request = request
        request["lang"] = Lang.shared.code
        guard send(request) else {
            saving = false
            fail(Self.notLinked)
            return
        }
        timeout?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.timeout = nil
            self.saving = false
            self.fail(T("휴대폰이 응답하지 않습니다. 휴대폰의 Soras 앱이 최신 버전인지, 화면에 떠 있는지 확인해 주세요"))
        }
        timeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }

    /// Without anything to show the whole panel says it; otherwise it is a line at the bottom
    private func fail(_ text: String) {
        if cats.isEmpty || phase == .loading { phase = .failed(text) } else { say(text, bad: true) }
    }

    private func say(_ text: String, bad: Bool) {
        noteClear?.cancel()
        note = SettingsNote(text: text, bad: bad)
        let w = DispatchWorkItem { [weak self] in withAnimation(.easeInOut(duration: 0.25)) { self?.note = nil } }
        noteClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (bad ? 7 : 4), execute: w)
    }

    // MARK: answers

    func receive(_ data: Data) {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if j["closed"] as? Bool == true { return }
        timeout?.cancel(); timeout = nil
        guard j["ok"] as? Bool == true else {
            saving = false
            fail(j["error"] as? String ?? T("휴대폰에서 설정을 처리하지 못했습니다"))
            return
        }
        var list: [PhoneCategory] = []
        for c in j["cats"] as? [[String: Any]] ?? [] {
            let items = (c["items"] as? [[String: Any]] ?? []).compactMap(PhoneSetting.init)
            list.append(PhoneCategory(id: c["id"] as? String ?? "", title: c["title"] as? String ?? "", items: items))
        }
        // rows coming and going (a setting that shows or hides others) move with the block's spring
        let sameShape = list.map { $0.items.map(\.id) } == cats.map { $0.items.map(\.id) }
        let update = {
            self.cats = list
            self.dirtyCount = j["dirty"] as? Int ?? 0
            self.needsRestart = j["restart"] as? Bool ?? false
            self.streaming = j["streaming"] as? Bool ?? false
            if !list.contains(where: { $0.id == self.selected }) { self.selected = list.first?.id ?? "" }
            self.phase = .ready
        }
        if sameShape && phase == .ready { update() } else { withAnimation(ChromeModel.spring, update) }

        if let e = j["error"] as? String { say(e, bad: true) }
        else if let msg = j["msg"] as? String { say(msg, bad: false) }
        if j["applied"] as? Bool == true {
            saving = false
            onApplied(applying, j["restarted"] as? Bool ?? false)
            applying = 0
        }
    }
}

// MARK: - Views

/// The whole settings of the phone app: categories on the left, the chosen one in columns on the right,
/// the save button at the bottom. As wide as the window allows and as tall as its texts need
/// (nothing is cut short); only when that is more than the window has, the settings scroll.
struct SettingsPanel: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject var p: PhoneSettingsModel
    /// The way to the Mac's own status display settings (only where the pill's pages are: the picture window)
    var hudLink = true
    @State private var gridHeight: CGFloat = 0

    private let sidebarWidth: CGFloat = 192, headerHeight: CGFloat = 46, footerHeight: CGFloat = 56, rowHeight: CGFloat = 30

    var body: some View {
        Group {
            if p.cats.isEmpty {
                waiting
            } else {
                full
            }
        }
        .font(.system(size: 12.5))
    }

    /// Before the phone has answered (or when it cannot)
    var waiting: some View {
        VStack(spacing: 12) {
            if case .failed(let why) = p.phase {
                Image(systemName: "iphone.slash").font(.system(size: 22)).foregroundStyle(.secondary)
                VStack(spacing: 4) {
                    Text(why).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    // no phone: what to do, a little dimmer, and where the Android app is
                    if why == PhoneSettingsModel.notLinked {
                        Text(T("Soras Android를 실행해 주세요")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    SoftButton { p.retry() } label: {
                        Text(T("다시 시도")).font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).frame(height: 26)
                    }
                    if why == PhoneSettingsModel.notLinked {
                        SoftButton { NSWorkspace.shared.open(SorasLinks.android) } label: {
                            HStack(spacing: 6) {
                                GitHubMark().fill(Color.ink.opacity(0.94)).frame(width: 13, height: 13)
                                Text(T("Android 앱 받기")).font(.system(size: 12, weight: .medium))
                            }
                            .padding(.horizontal, 12).frame(height: 26)
                        }
                        .help(SorasLinks.android.absoluteString)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
                Text(T("휴대폰에서 설정을 불러오는 중…")).foregroundStyle(.secondary)
            }
        }
        .frame(width: 380)
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 22)
    }

    /// How wide the settings are once the phone has sent them (nil while waiting: then they are as wide as they need)
    static func width(_ m: ChromeModel, _ p: PhoneSettingsModel) -> CGFloat? {
        p.cats.isEmpty ? nil : min(max(m.viewSize.width - 28, 560), 1560)
    }

    private var full: some View {
        // nearly the whole window
        let width = SettingsPanel.width(m, p) ?? 560
        let room = max(m.viewSize.height - m.topInset - 6 - 40 - 12, 300)
        let contentWidth = width - sidebarWidth - 1 - 28
        let columns = max(1, min(4, Int((contentWidth + 10) / 292)))
        let sidebarNatural = CGFloat(p.cats.count) * (rowHeight + 2) + 14
        let bodyHeight = min(max(gridHeight + headerHeight + 12, sidebarNatural), room - footerHeight)
        let cat = p.category
        let columnWidth = (contentWidth - CGFloat(columns - 1) * 10) / CGFloat(columns)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.vertical) { sidebar }
                    .scrollIndicators(.never)
                    .frame(width: sidebarWidth, height: bodyHeight)
                Rectangle().fill(Color.ink.opacity(0.12)).frame(width: 1, height: bodyHeight - 14)
                VStack(alignment: .leading, spacing: 0) {
                    if let cat {
                        header(cat)
                        ScrollView(.vertical) {
                            SettingsGrid(items: cat.items, columns: columns, columnWidth: columnWidth, p: p)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                    if gridHeight == 0 { gridHeight = h } else { withAnimation(ChromeModel.spring) { gridHeight = h } }
                                }
                                .id(cat.id)
                                .transition(.opacity)
                        }
                        .scrollIndicators(gridHeight + headerHeight + 12 > bodyHeight + 1 ? .automatic : .never)
                        .frame(height: max(bodyHeight - headerHeight, 60))
                    }
                }
                .padding(.horizontal, 14)
                .frame(width: contentWidth + 28, height: bodyHeight, alignment: .topLeading)
            }
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
            footer
        }
        .frame(width: width)
    }

    private var sidebar: some View {
        VStack(spacing: 2) {
            ForEach(p.cats) { c in
                SidebarRow(cat: c, selected: c.id == p.category?.id, height: rowHeight) {
                    withAnimation(.easeInOut(duration: 0.18)) { p.selected = c.id }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
    }

    func header(_ cat: PhoneCategory) -> some View {
        HStack(spacing: 10) {
            CategoryIcon(cat: cat, size: 24)
            Text(cat.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            if !cat.note.isEmpty {
                Text(cat.note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if hudLink && cat.id == "category_perf_monitor_settings" {
                SoftButton { m.go(.hud) } label: {
                    HStack(spacing: 4) {
                        Text(T("Mac 상태 표시 설정"))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 24)
                }
            }
        }
        .frame(height: headerHeight)
    }

    var footer: some View {
        let restarting = m.state.restartPhase != 0
        let n = p.dirtyCount
        return HStack(spacing: 10) {
            Group {
                if let note = p.note {
                    Label(note.text, systemImage: note.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(note.bad ? Color.orange : Color.green)
                } else if n == 0 {
                    Label(p.streaming ? T("바뀐 설정 없음") : T("바뀐 설정 없음 · 지금은 스트리밍 중이 아닙니다"), systemImage: "iphone")
                        .foregroundStyle(.secondary)
                } else {
                    Label(T("변경 %@개 · ", "\(n)") + (p.needsRestart ? T("저장하면 세션을 다시 시작합니다")
                                               : p.streaming ? T("세션을 다시 시작하지 않아도 됩니다") : T("다음 스트리밍부터 적용됩니다")),
                          systemImage: "pencil.circle.fill")
                }
            }
            .font(.system(size: 12)).lineLimit(2)
            .transition(.opacity)
            Spacer(minLength: 8)
            SoftButton { p.revert() } label: {
                Text(T("되돌리기")).font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 14).frame(height: 28)
            }
            .disabled(n == 0 || p.saving || restarting)
            Button { p.apply() } label: {
                Text(restarting ? T("세션 재시작 중…") : p.saving ? T("저장 중…") : p.needsRestart ? T("저장 후 세션 재시작") : T("적용"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 168).frame(height: 24)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.glassProminent)
            .disabled(n == 0 || p.saving || restarting)
        }
        .padding(.horizontal, 16)
        .frame(height: footerHeight)
        .animation(.easeInOut(duration: 0.2), value: p.note)
        .animation(.easeInOut(duration: 0.2), value: n)
        .animation(.easeInOut(duration: 0.2), value: p.needsRestart)
    }
}

/// The same settings filling a window that is a sidebar and a page (the phone's computers): the categories take
/// the sidebar's place under the window's buttons, the chosen category takes the page's. Nothing floats over
/// the window: the app keeps everything in the one window.
struct SettingsFill: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject var p: PhoneSettingsModel
    var sidebarWidth: CGFloat
    /// Room at the top of the sidebar for the window's buttons and the way back to the first screen
    var topClear: CGFloat = 50
    /// What is on it is to be seen (the surface itself is always drawn: it is what grows out of the gear)
    var shown = true
    /// … and is in its place (before that it waits a little to the right: it slides in, and lands like jelly)
    var placed = true
    /// Room kept at the end of the title line for the window's "설정 닫기" button
    var closeRoom: CGFloat = 0
    /// How far to the right what is on it waits, and how small
    static let slide: CGFloat = 64
    static let small: CGFloat = 0.96

    var body: some View {
        let parts = SettingsPanel(m: m, p: p, hudLink: false)
        HStack(spacing: 0) {
            side
                .modifier(SlideIn(shown: shown, placed: placed))
                .frame(width: sidebarWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
                .background(Color(nsColor: BrowseColors.sidebar))
            page(parts)
                .modifier(SlideIn(shown: shown, placed: placed))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .background(Color(nsColor: BrowseColors.page))
        }
        .font(.system(size: 12.5))
    }

    private struct SlideIn: ViewModifier {
        var shown: Bool
        var placed: Bool
        func body(content: Content) -> some View {
            content
                .scaleEffect(placed ? 1 : SettingsFill.small)
                .offset(x: placed ? 0 : SettingsFill.slide)
                .opacity(shown ? 1 : 0)
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: topClear)
            Text(T("Soras 설정")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.bottom, 6)
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(p.cats) { c in
                        SidebarRow(cat: c, selected: c.id == p.category?.id, height: 30) {
                            withAnimation(.easeInOut(duration: 0.18)) { p.selected = c.id }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.never)
        }
    }

    private func page(_ parts: SettingsPanel) -> some View {
        VStack(spacing: 0) {
            // the category's name, on the line of the window's buttons, and the close button at its end
            HStack(spacing: 10) {
                if let cat = p.category, !p.cats.isEmpty { parts.header(cat) } else { Spacer(minLength: 0) }
                Color.clear.frame(width: closeRoom, height: 1)
            }
            .padding(.leading, 24).padding(.trailing, 16)
            .frame(height: 46)

            if p.cats.isEmpty {
                parts.waiting.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let cat = p.category {
                GeometryReader { g in
                    let contentWidth = max(g.size.width - 48, 240)
                    let columns = max(1, min(4, Int((contentWidth + 10) / 292)))
                    let columnWidth = (contentWidth - CGFloat(columns - 1) * 10) / CGFloat(columns)
                    ScrollView(.vertical) {
                        SettingsGrid(items: cat.items, columns: columns, columnWidth: columnWidth, p: p)
                            .id(cat.id)
                            .transition(.opacity)
                            .padding(.horizontal, 24).padding(.top, 4)
                            .frame(width: g.size.width, alignment: .topLeading)
                    }
                }
                Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
                parts.footer.padding(.horizontal, 8)
            }
        }
    }
}

/// What grows out of a button until it fills the window: the button's round shape at 0, the whole of `rect` at 1
struct RevealShape: Shape {
    /// The button's frame, in the same space as the shape's own rect
    var from: CGRect
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let t = progress
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        let r = CGRect(x: mix(from.minX, rect.minX), y: mix(from.minY, rect.minY),
                       width: max(mix(from.width, rect.width), 1), height: max(mix(from.height, rect.height), 1))
        // round like the button until it is nearly there (a window's own corners clip the rest)
        let radius = max(min(from.width, from.height) / 2 * (1 - t) + 26 * t * (1 - t) * 4 * 0.5, 0)
        return Path(roundedRect: r, cornerRadius: min(radius, min(r.width, r.height) / 2), style: .continuous)
    }
}

/// Fades with the same progress: nothing at 0, all there a little way in (so the surface does not pop out of the button)
struct RevealFade: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View { content.opacity(Double(min(max(progress * 6, 0), 1))) }
}

/// A category's icon as System Settings draws one: white, on a rounded tile in the category's colour
struct CategoryIcon: View {
    var cat: PhoneCategory
    var size: CGFloat
    var body: some View {
        Image(systemName: cat.symbol)
            .symbolVariant(.fill)
            .font(.system(size: size * 0.54, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [cat.tint.opacity(0.86), cat.tint], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

private struct SidebarRow: View {
    var cat: PhoneCategory
    var selected: Bool
    var height: CGFloat
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CategoryIcon(cat: cat, size: 20)
                Text(cat.title).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(selected ? Color.white : Color.ink)
                Spacer(minLength: 0)
                if cat.dirty { ChangedDot(light: selected) }
            }
            .padding(.horizontal, 7)
            .frame(height: height)
            // (the chosen one in the accent colour, as System Settings shows it)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Color.accentColor : Color.ink.opacity(hover ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// The gear in the pill. A dot on it says there are changes that were not saved yet.
struct GearButton: View {
    @ObservedObject var m: ChromeModel
    @ObservedObject var p: PhoneSettingsModel
    var body: some View {
        let open = m.open == .settings
        PillButton(active: open) { m.toggle(.settings) } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .medium))
                .rotationEffect(.degrees(open ? 90 : 0))
                .overlay(alignment: .topTrailing) {
                    if p.dirtyCount > 0 && !open { ChangedDot().offset(x: 5, y: -4).transition(.scale.combined(with: .opacity)) }
                }
        }
        .help(p.dirtyCount > 0 ? T("Soras 전체 설정 · 저장하지 않은 변경 %@개", "\(p.dirtyCount)") : T("Soras 전체 설정"))
        .accessibilityLabel(T("Soras 전체 설정"))
    }
}

/// Marks what differs from the saved settings
struct ChangedDot: View {
    /// On the accent colour (it would not show in its own blue there)
    var light = false
    var body: some View {
        Circle().fill(light ? Color.white : Color(red: 0.35, green: 0.68, blue: 1.0)).frame(width: 6, height: 6)
            .accessibilityLabel(T("변경됨"))
    }
}

/// The settings of one category, top to bottom in as many columns as fit
private struct SettingsGrid: View {
    var items: [PhoneSetting]
    var columns: Int
    var columnWidth: CGFloat
    @ObservedObject var p: PhoneSettingsModel

    /// One card: a setting, and the ones that come out of it (a switch and what it brings out)
    struct Card: Identifiable, Equatable {
        var main: PhoneSetting
        var inside: [PhoneSetting] = []
        var id: String { main.id }
        func height(_ width: CGFloat) -> CGFloat {
            inside.reduce(main.rowHeight(width: width)) { $0 + $1.rowHeight(width: width) - 4 }
        }
    }

    static func cards(_ items: [PhoneSetting]) -> [Card] {
        var out: [Card] = []
        for it in items {
            if !it.under.isEmpty, let i = out.lastIndex(where: { $0.main.id == it.under }) {
                out[i].inside.append(it)
            } else {
                out.append(Card(main: it))
            }
        }
        return out
    }

    /// In the phone's order, column after column, each about equally tall
    static func split(_ items: [PhoneSetting], _ columns: Int, _ width: CGFloat) -> [[Card]] {
        let cards = SettingsGrid.cards(items)
        let n = max(1, min(columns, cards.count))
        let heights = cards.map { $0.height(width) }
        let total = heights.reduce(0, +)
        guard n > 1, total > 0 else { return [cards] }
        var out = Array(repeating: [Card](), count: n)
        var before: CGFloat = 0, col = 0
        for (it, h) in zip(cards, heights) {
            col = max(col, min(n - 1, Int((before + h / 2) / (total / CGFloat(n)))))
            out[col].append(it)
            before += h
        }
        return out.filter { !$0.isEmpty }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(SettingsGrid.split(items, columns, columnWidth).enumerated()), id: \.offset) { _, column in
                VStack(spacing: 6) {
                    ForEach(column) { card in
                        if card.inside.isEmpty {
                            SettingRow(item: card.main, p: p)
                        } else {
                            // the switch, and under it, in the same card, what it brings out
                            VStack(spacing: 0) {
                                SettingRow(item: card.main, p: p, inCard: true)
                                ForEach(card.inside) { sub in
                                    Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, 10)
                                    SettingRow(item: sub, p: p, inCard: true)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.ink.opacity(0.06)))
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: column.map { $0.inside.map(\.id) })
            }
        }
        .padding(.bottom, 12)
    }
}

/// One setting: what it is on the left, its control on the right, what it does underneath (all of it, on as
/// many lines as it takes)
struct SettingRow: View {
    static let pickerWidth: CGFloat = 180      // widest a list's button gets
    var item: PhoneSetting
    @ObservedObject var p: PhoneSettingsModel
    /// Part of a card shared with other settings (the card draws the background)
    var inCard = false
    @State private var hover = false
    @State private var typed = ""              // edit field / typed custom value
    @State private var typing = false          // the custom value field of a Mac list is out
    @State private var editing = false         // the text field of a text setting is out (it was clicked)
    @State private var dragging: Double?       // slider being moved
    @State private var armed = false           // delete button pressed once
    @FocusState private var focused: Bool

    private var usable: Bool { item.enabled && item.lock.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if item.kind == .info {
                Label {
                    Text(item.summary).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.title).font(.system(size: 12.5, weight: .medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                if item.dirty { ChangedDot() }
                                if !item.lock.isEmpty { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
                            }
                            // a switch is narrow: its text stays beside it
                            if item.kind == .check { explanation }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        control
                    }
                    // under a wide control the text gets the whole width
                    if item.kind != .check { explanation }
                }
                if item.kind == .seek { seekRow }
                if typing { customRow }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: inCard ? 0 : 11, style: .continuous)
            .fill(Color.ink.opacity(hover && usable ? (inCard ? 0.06 : 0.12) : (inCard ? 0 : 0.06))))
        .opacity(usable || item.kind == .info || item.kind == .link ? 1 : 0.5)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .onAppear { typed = item.kind == .edit ? item.text : "" }
        .onChange(of: item.text) { _, new in if item.kind == .edit && !focused { typed = new } }
        .onChange(of: focused) { _, now in if !now { editing = false } }
    }

    /// What the setting does: never cut short, the row grows downward with it
    @ViewBuilder private var explanation: some View {
        if !item.subtitle.isEmpty {
            Text(item.subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The box of a text field, drawn by us. (The system's bordered field showed up black for a moment each
    /// time a category came in: its border is drawn by AppKit, which is late over the glass.)
    private func boxed<V: View>(_ content: V) -> some View {
        content
            .font(.system(size: 12))
            .padding(.horizontal, 7).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.ink.opacity(focused ? 0.2 : 0.11)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.ink.opacity(focused ? 0.5 : 0.16), lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: focused)
    }

    /// A real text field (only on screen while something is being typed)
    private func field(_ placeholder: String) -> some View {
        boxed(TextField(placeholder, text: $typed).textFieldStyle(.plain).focused($focused))
            .onTapGesture { focused = true }
    }

    /// The value of a text setting. Until it is clicked it is plain SwiftUI text that looks like the field:
    /// the letters of a real text field are drawn by AppKit too, and flickered when a category faded in.
    @ViewBuilder private var editField: some View {
        if editing {
            field("").onSubmit {
                if typed != item.text { p.set(item, text: typed) }
                focused = false
            }
        } else {
            Button {
                editing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
            } label: {
                boxed(Text(typed).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading))
            }
            .buttonStyle(.plain).disabled(!usable)
            .accessibilityLabel(item.title).accessibilityValue(typed)
        }
    }

    @ViewBuilder private var control: some View {
        switch item.kind {
        case .check:
            Toggle("", isOn: Binding(get: { item.on }, set: { p.set(item, on: $0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!usable)
        case .list:
            Picker("", selection: Binding(get: { item.text }, set: { v in
                if !item.custom.isEmpty && v == "custom" {
                    typed = item.custom == "res" ? item.text : ""
                    withAnimation(ChromeModel.spring) { typing = true }
                    focused = true
                } else if v != item.text {
                    if typing { withAnimation(ChromeModel.spring) { typing = false } }
                    p.set(item, text: v)
                }
            })) {
                ForEach(Array(item.values.enumerated()), id: \.offset) { i, v in
                    Text(i < item.entries.count ? item.entries[i] : v).tag(v)
                }
                if !item.values.contains(item.text) { Text(item.text.isEmpty ? "–" : item.text).tag(item.text) }
            }
            .labelsHidden().controlSize(.small).frame(maxWidth: SettingRow.pickerWidth).fixedSize().disabled(!usable)
        case .seek:
            Text(item.seekText(dragging.map { Int($0) } ?? item.number))
                .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
        case .edit:
            HStack(spacing: 5) {
                editField.frame(width: 96)
                if typed != item.text {
                    small(T("확인")) { p.set(item, text: typed) }.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: typed != item.text)
        case .link:
            small(T("Mac에서 열기")) {
                if let u = URL(string: item.url), u.scheme == "https" || u.scheme == "http" { NSWorkspace.shared.open(u) }
            }
            .disabled(!(item.url.hasPrefix("https://") || item.url.hasPrefix("http://")))
        case .action:
            small(armed ? T("한 번 더 누르면 지워집니다") : T("지우기"), tint: armed ? ChromeModel.mutedRed : nil) {
                if armed { armed = false; p.action(item) } else {
                    withAnimation(.easeOut(duration: 0.15)) { armed = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation(.easeOut(duration: 0.15)) { armed = false } }
                }
            }
            .disabled(!usable)
        case .phone:
            Text(T("휴대폰에서만")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 20)
                .background(Capsule().strokeBorder(Color.ink.opacity(0.2)))
        case .info:
            EmptyView()
        }
    }

    /// Slider with a step button at each end for exact values
    private var seekRow: some View {
        let value = dragging ?? Double(item.number)
        return HStack(spacing: 7) {
            small(systemImage: "minus") { p.set(item, number: item.number - item.step) }
                .disabled(!usable || item.number <= item.min)
            Slider(value: Binding(get: { value }, set: { dragging = $0 }),
                   in: Double(item.min)...Double(item.max)) { editing in
                if !editing, let v = dragging {
                    p.set(item, number: Int(v.rounded()))
                    dragging = nil
                }
            }
            .controlSize(.small)
            .disabled(!usable)
            small(systemImage: "plus") { p.set(item, number: item.number + item.step) }
                .disabled(!usable || item.number >= item.max)
        }
    }

    /// Typing a resolution / frame rate that is not in the list
    private var customRow: some View {
        HStack(spacing: 6) {
            field(item.custom == "res" ? "3456x2234" : "144")
                .onSubmit(sendCustom)
            small(T("확인"), action: sendCustom).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
            small(T("취소")) { withAnimation(ChromeModel.spring) { typing = false } }
        }
        .transition(.opacity)
    }
    private func sendCustom() {
        let t = typed.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        p.set(item, custom: t)
        withAnimation(ChromeModel.spring) { typing = false }
    }

    private func small(_ title: String = "", systemImage: String? = nil, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        SoftButton(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 9, weight: .bold)).frame(width: 22, height: 20)
                } else {
                    Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(tint ?? Color.ink)
                        .padding(.horizontal, 10).frame(height: 22)
                }
            }
        }
    }
}

/// Where Soras is to be had
enum SorasLinks {
    /// The Android app (its APK): the latest Soras release on GitHub
    static let android = URL(string: "https://github.com/Maroso0321/soras/releases/latest")!
}

/// "설정 닫기", at the top right of the settings that fill the window (Esc does the same). The gear in it is the
/// one that was pressed: it flies up here as the settings open, and back as they close (FlyingGear).
struct SettingsCloseButton: View {
    /// What is on the settings is there (its text shows) / how far the settings are open (its gear shows at 1)
    var shown: Bool
    var progress: CGFloat
    var close: () -> Void
    /// Where its gear is in the window (told to the one that flies)
    @Binding var gear: CGRect
    @State private var over = false
    static let gearSize: CGFloat = 12

    var body: some View {
        Button(action: close) {
            HStack(spacing: 5) {
                Image(systemName: "gearshape.fill").font(.system(size: Self.gearSize, weight: .semibold))
                    .rotationEffect(.degrees(90))
                    .modifier(Landed(progress: progress))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("browse")) } action: { gear = $0 }
                Text(T("설정 닫기")).font(.system(size: 12, weight: .medium))
                    .opacity(shown ? 1 : 0)
            }
            .padding(.horizontal, 11).frame(height: 26)
            .background(Capsule().fill(Color.ink.opacity(over ? 0.18 : 0.09)).opacity(shown ? 1 : 0))
            .overlay(Capsule().stroke(Color.ink.opacity(0.10), lineWidth: 0.5).opacity(shown ? 1 : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .disabled(!shown)   // (the settings are kept while closed: Esc is not theirs then)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
        .accessibilityLabel(T("설정 닫기"))
    }

    private struct Landed: ViewModifier, Animatable {
        var progress: CGFloat
        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }
        func body(content: Content) -> some View { content.opacity(progress >= 0.985 ? 1 : 0) }
    }
}

/// The gear on its way between the button that opens the settings and "설정 닫기": up in a bow, turning, and
/// smaller as it gets there. Nothing of it shows at either end (the buttons' own gears do).
struct FlyingGear: View, Animatable {
    var from: CGRect
    var to: CGRect
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        let t = min(max(progress, 0), 1)
        let x = from.midX + (to.midX - from.midX) * t
        let lift = sin(t * .pi) * min(abs(to.midX - from.midX) * 0.12, 46)
        let y = from.midY + (to.midY - from.midY) * t - lift
        let size = 18 + (SettingsCloseButton.gearSize - 18) * t
        Image(systemName: "gearshape.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Color.ink)
            .rotationEffect(.degrees(90 + 360 * Double(1 - t)))
            .shadow(color: .black.opacity(0.3 * Double(sin(t * .pi))), radius: 6, y: 3)
            .position(x: x, y: y)
            .opacity(progress > 0.015 && progress < 0.985 && to.width > 0 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
