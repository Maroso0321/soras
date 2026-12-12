// Selucid in the macOS menu bar: the same controls as the glass pill, for when Selucid is a
// normal window (in full screen the menu bar is hidden and the pill is used instead).
// Every menu is rebuilt from the model each time it opens.

import AppKit

/// Menu item that runs a closure
final class ActionItem: NSMenuItem {
    private var handler: () -> Void = {}
    convenience init(_ title: String, on: Bool = false, enabled: Bool = true, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.handler = handler
        target = self
        state = on ? .on : .off
        isEnabled = enabled
    }
    @objc private func fire() { handler() }
}

/// Slider inside a menu, with its value written next to it
final class SliderMenuView: NSView {
    private let slider: NSSlider
    private let label = NSTextField(labelWithString: "")
    private let text: (Double) -> String
    private let changed: (Double, Bool) -> Void   // (value, finished)
    init(value: Double, range: ClosedRange<Double>, enabled: Bool,
         text: @escaping (Double) -> String, changed: @escaping (Double, Bool) -> Void) {
        slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        self.text = text; self.changed = changed
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 30))
        slider.frame = NSRect(x: 20, y: 4, width: 160, height: 22)
        slider.isEnabled = enabled
        slider.target = self; slider.action = #selector(moved)
        label.frame = NSRect(x: 188, y: 6, width: 82, height: 18)
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = enabled ? .labelColor : .disabledControlTextColor
        label.stringValue = text(value)
        addSubview(slider); addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func moved() {
        label.stringValue = text(slider.doubleValue)
        let done = NSApp.currentEvent?.type == .leftMouseUp
        changed(slider.doubleValue, done)
    }
}

final class MenuBar: NSObject, NSMenuDelegate {
    let m: ChromeModel
    private let appMenu = NSMenu()
    private var built: NSMenu?
    private let viewMenu = NSMenu(title: T("화면")), soundMenu = NSMenu(title: T("소리")), streamMenu = NSMenu(title: T("스트림"))
    /// There only while the settings are off the pill (ChromeModel.pillSettings): the way to their window
    private let settingsMenu = NSMenu(title: T("설정"))
    /// "Start the Android side by itself when the phone app is found" (the switch on the first screen)
    var autoStart: () -> Bool = { false }
    var setAutoStart: (Bool) -> Void = { _ in }
    /// Back to the first screen (the Android side and the scrcpy screen have it)
    var backToStart: (() -> Void)?
    init(model: ChromeModel) { m = model }

    private var mode = AppMode.start
    /// Quits the whole app (set by AppDelegate: Moonlight's side has to let go first)
    var quit: (() -> Void)?
    /// The first screen and Moonlight get the short menu; the Android side gets its controls too
    func build(mode: AppMode) -> NSMenu {
        self.mode = mode
        let phone = mode == .phone
        // built a second time when the first screen hands over: a menu can hang under one item only
        built?.items.forEach { $0.submenu = nil }
        let main = NSMenu()
        built = main
        appMenu.delegate = self
        appMenu.autoenablesItems = false
        add(appMenu, to: main)
        fill(appMenu)   // the shortcuts must work before the menu was ever opened
        if phone && !m.pillSettings {
            settingsMenu.delegate = self
            settingsMenu.autoenablesItems = false
            add(settingsMenu, to: main)
            fill(settingsMenu)   // (its shortcut, too, before the menu was ever opened)
        }
        if phone {
            for menu in [viewMenu, soundMenu, streamMenu] {
                menu.delegate = self
                menu.autoenablesItems = false
                add(menu, to: main)
            }
        }
        let windowMenu = NSMenu(title: T("윈도우"))
        windowMenu.addItem(withTitle: T("닫기"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: T("최소화"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        add(windowMenu, to: main)
        // full screen lives in "화면", but its shortcut must work before that menu was ever opened
        if phone { fill(viewMenu) }
        return main
    }
    private func add(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    /// The "설정" title in the app's own menu bar, asked of the menu bar itself (nil: it is not there, or not
    /// laid out yet: a menu just put in has no place for a moment)
    private func settingsTitleItem() -> (AXUIElement, NSRect)? {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let app = AXUIElementCreateApplication(getpid())
        var bar: CFTypeRef?, kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success,
              let items = kids as? [AXUIElement] else { return nil }
        for i in items {
            var t: CFTypeRef?, pos: CFTypeRef?, size: CFTypeRef?
            guard AXUIElementCopyAttributeValue(i, kAXTitleAttribute as CFString, &t) == .success,
                  (t as? String) == settingsMenu.title,
                  AXUIElementCopyAttributeValue(i, kAXPositionAttribute as CFString, &pos) == .success,
                  AXUIElementCopyAttributeValue(i, kAXSizeAttribute as CFString, &size) == .success,
                  let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { continue }
            var p = CGPoint.zero, z = CGSize.zero
            AXValueGetValue(pos as! AXValue, .cgPoint, &p); AXValueGetValue(size as! AXValue, .cgSize, &z)
            if z.width > 4, z.height > 4 { return (i, NSRect(x: p.x, y: top - p.y - z.height, width: z.width, height: z.height)) }
        }
        return nil
    }
    /// Where the "설정" title is on the screen whose menu bar is in use: `screen`, the one the stream's window
    /// is on (every screen has a menu bar of its own, with the titles at the same places from its left end).
    /// exact: the menu bar said so itself; otherwise a guess (the first title after the app's name).
    func settingsTitle(on screen: NSScreen?) -> (rect: NSRect, exact: Bool) {
        let scr = screen ?? NSScreen.main ?? NSScreen.screens.first
        let frame = scr?.frame ?? .zero
        let barHeight = max(24, frame.maxY - (scr?.visibleFrame.maxY ?? frame.maxY))
        if var r = settingsTitleItem()?.1 {
            // (told for another screen's menu bar: the same place from the left on this one)
            if let told = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: r.midX, y: r.midY)) }), told != scr {
                r.origin.x = frame.minX + (r.minX - told.frame.minX)
                r.origin.y = frame.maxY - (told.frame.maxY - r.minY)
            }
            return (r, true)
        }
        let name = (Bundle.main.infoDictionary?["CFBundleName"] as? String) ?? "Soras"
        let w = TextMeasure.width(settingsMenu.title, 13, .regular) + 22
        let x = 44 + TextMeasure.width(name, 13, .bold) + 22
        return (NSRect(x: frame.minX + x, y: frame.maxY - barHeight, width: w, height: barHeight), false)
    }
    /// The "설정" menu drops open, as when its title is clicked (to show where the settings went)
    func openSettingsMenu(on screen: NSScreen?) {
        guard built?.items.contains(where: { $0.submenu === settingsMenu }) == true else { return }
        if let item = settingsTitleItem()?.0, AXUIElementPerformAction(item, kAXPressAction as CFString) == .success { return }
        let r = settingsTitle(on: screen).rect
        settingsMenu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: r.minY - 2), in: nil)
    }

    private func info(_ text: String) -> NSMenuItem {
        let i = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }
    private func submenu(_ title: String, enabled: Bool = true, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        sub.autoenablesItems = false
        items.forEach(sub.addItem)
        item.submenu = sub
        item.isEnabled = enabled
        return item
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = m.state, p = m.pick, l = m.live
        if menu === settingsMenu {
            let open = ActionItem(T("Soras 설정 열기…")) { [m] in m.openPlainSettings() }
            open.keyEquivalent = ","; open.keyEquivalentModifierMask = [.command]
            menu.addItem(open)
            menu.addItem(.separator())
            menu.addItem(ActionItem(T("다이나믹 아일랜드에 설정 표시"), on: false) { [m] in m.setPillSettings(true) })
            return
        }
        if menu === appMenu {
            if mode == .phone || mode == .browse || mode == .scrcpy, let back = backToStart {
                let item = ActionItem(mode == .phone ? T("PC 목록으로") : T("홈 화면으로")) { back() }
                item.keyEquivalent = "h"; item.keyEquivalentModifierMask = [.command, .shift]
                menu.addItem(item)
            }
            menu.addItem(ActionItem(T("연결 시 즉시 실행"), on: autoStart()) { [self] in setAutoStart(!autoStart()) })
            menu.addItem(.separator())
            menu.addItem(ActionItem(T("업데이트 확인…")) { UpdateCheck.shared.checkNow() })
            menu.addItem(ActionItem(T("자동으로 업데이트 확인"), on: UpdateCheck.shared.on) { UpdateCheck.shared.on.toggle() })
            if !CGPreflightScreenCaptureAccess() {
                // without it the glass behind Selucid's own screens is worked out again and again (GPU)
                menu.addItem(ActionItem(T("화면 기록 권한 켜기 (GPU 절약)…")) { ScreenGrab.openSettings() })
            }
            menu.addItem(.separator())
            let quitItem = ActionItem(T("Soras 종료")) { [weak self] in (self?.quit ?? { NSApp.terminate(nil) })() }
            quitItem.keyEquivalent = "q"
            menu.addItem(quitItem)
        } else if menu === viewMenu {
            let fs = NSMenuItem(title: s.fullscreen ? T("전체 화면 종료") : T("전체 화면 시작"),
                                action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            fs.keyEquivalentModifierMask = [.command, .control]
            menu.addItem(fs)
            menu.addItem(.separator())
            menu.addItem(ActionItem(T("다이나믹 아일랜드에 설정 표시"), on: m.pillSettings) { [m] in m.setPillSettings(!m.pillSettings) })
            menu.addItem(.separator())
            menu.addItem(ActionItem(T("스트리밍 상태 표시"), on: s.hudOn) { [m] in m.setHud(!m.state.hudOn) })
            let hud = m.hud
            menu.addItem(submenu(T("표시 수준"), (0..<5).map { i in
                ActionItem(HudConfig.levelNames[i], on: hud.level == i) { [m] in m.setHudLevel(i) }
            }))
            menu.addItem(submenu(T("위치"), (0..<5).map { i in
                ActionItem(HudConfig.positionNames[i], on: hud.position == i) { [m] in m.hud.position = i }
            }))
        } else if menu === soundMenu {
            menu.addItem(ActionItem(T("음소거"), on: s.muted) { [m] in m.setMuted(!m.state.muted) })
            menu.addItem(.separator())
            menu.addItem(info(T("볼륨")))
            let item = NSMenuItem()
            item.view = SliderMenuView(value: Double(m.volume), range: 0...1, enabled: !s.muted,
                                       text: { "\(Int(($0 * 100).rounded()))%" },
                                       changed: { [m] v, done in m.setVolume(Float(v), final: done) })
            menu.addItem(item)
        } else if menu === streamMenu {
            if l.streaming {
                menu.addItem(info("\(l.width)×\(l.height)" + (l.hdr ? " · HDR" : "") + " · \(l.fps) fps · " + String(format: "%.1f Mbps", l.mbps)))
                if l.hasPhone {
                    menu.addItem(info(T("핑 %@ ms · 호스트 ", "\(l.pingMs)") + String(format: "%.1f ms", l.hostMs) + T(" · 손실 ") + String(format: "%.1f%%", l.lossPct)))
                }
            } else {
                menu.addItem(info(m.summary))
            }
            menu.addItem(.separator())
            menu.addItem(ActionItem(T("Soras 전체 설정…")) { [m] in m.reveal(.settings) })
            menu.addItem(ActionItem(T("세션 종료…"), enabled: m.canEnd) { [m] in m.askEnd() })
            menu.addItem(.separator())
            guard s.haveConfig else { menu.addItem(info(T("스마트폰 설정을 기다리는 중"))); return }
            let canEdit = m.canEdit
            menu.addItem(submenu(T("해상도"), enabled: canEdit && p.split == 0, m.resOptions.map { o in
                ActionItem(o.label, on: p.split == 0 && o.w == p.w && o.h == p.h) { [m] in m.pickResolution(o.w, o.h) }
            }))
            let splitOk = canEdit && s.splitAllowed
            menu.addItem(submenu(T("화면 분할"), enabled: splitOk, [
                ActionItem(T("끔"), on: p.split == 0) { [m] in m.pickSplit(0) },
                ActionItem(T("원본"), on: p.split == 1) { [m] in m.pickSplit(1) },
                ActionItem("50%", on: p.split == 2) { [m] in m.pickSplit(2) },
            ]))
            if s.split != 0 {
                menu.addItem(ActionItem(T("지금 화면에 다시 맞추기"), enabled: canEdit && !m.splitFits) { [m] in m.refitSplit() })
            }
            menu.addItem(submenu(T("프레임"), enabled: canEdit, [30, 60, 90, 120].map { f in
                ActionItem("\(f) FPS", on: p.fps == f) { [m] in m.pickFps(f) }
            }))
            let rec = m.recommendedKbps
            let rate = NSMenuItem()
            rate.view = SliderMenuView(value: Double(p.kbps) / 1000, range: 5...300, enabled: canEdit,
                                       text: { "\(Int($0.rounded())) Mbps" },
                                       changed: { [m] v, _ in m.pickKbps(Int(v.rounded()) * 1000) })
            menu.addItem(submenu(T("비트레이트"), enabled: canEdit, [
                ActionItem(T("권장 (%@ Mbps)", "\(rec / 1000)"), on: p.kbps == rec) { [m] in m.pickKbps(m.recommendedKbps) },
                rate,
            ]))
            if let w = m.fpsWarning { menu.addItem(info(w)) }
            menu.addItem(.separator())
            if m.dirty {
                let (w, h) = m.pickedSize
                menu.addItem(info(T("바꿀 설정: %@×%@ · %@ FPS · %@ Mbps", "\(w)", "\(h)", "\(p.fps)", "\(p.kbps / 1000)")))
            }
            menu.addItem(ActionItem(m.applyTitle, enabled: canEdit && m.dirty) { [m] in m.applyPick() })
        }
    }
}
