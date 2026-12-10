// Glue between the C++ network host (net/panel_host.cpp) and the rest of Selucid.
// Every tick: hand the current Mac/phone state to the host, run the actions it approved,
// follow stream restarts, and draw the control-panel overlay.

import AppKit

final class PanelLink {
    unowned let app: AppDelegate
    private(set) var phoneConfig: PhoneConfig?
    /// Stream status display on/off; kept on this Mac (it used to be a setting on the phone)
    private var hudPref = UserDefaults.standard.object(forKey: "hudOn") as? Bool ?? true
    private var split = 0                  // split mode in use (0 off, 1 native, 2 half)
    private var splitPx = (0, 0)           // pixels of half the screen between menu bar/notch and Dock
    // stream restart in progress
    private(set) var restartPhase = 0      // 0 idle, 1 waiting for the old stream to stop, 2 waiting for the new one
    private var restartCard: UInt32 = 0
    private var restartAt = 0.0, phaseAt = 0.0
    private var pendingSplit = 0
    // overlay
    private var panelWasConnected = false
    private var panelLeftAt = -100.0
    private var timer: Timer?
    private var captureHintUntil = 0.0
    /// What the phone settings panel has to say for a moment (saved, restarted)
    private var settingsNotice: Notice?
    private var settingsNoticeUntil = 0.0
    /// "End session" was sent and the phone has not said yet how it went (0 = not waiting)
    private var endingSince = 0.0
    /// "End session" was sent and how it went is not known yet
    var ending: Bool { endingSince != 0 }

    init(app: AppDelegate) { self.app = app }

    func start() {
        if sl_host_start() == 0 { NSLog("Selucid: control panel host could not start") }
        app.chromeModel.onHudChanged = { [weak self] in self?.updateHudWanted() }
        updateHudWanted()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func onConfig(_ cfg: PhoneConfig) {
        phoneConfig = cfg
        // (a phone app that keeps "split screen" itself says which it is; with an older one it is kept here)
        if cfg.v2, restartPhase == 0 { split = cfg.split }
    }

    private var window: VideoWindow? { app.window as? VideoWindow }
    private var isFullscreen: Bool {
        guard let w = window else { return false }
        return w.covering || w.styleMask.contains(.fullScreen)
    }

    // MARK: tick

    private func tick() {
        let now = CACurrentMediaTime()
        updateSplitSize()
        followRestart(now)

        let r = app.receiver!
        var inp = SLHostInput()
        inp.phoneLinked = InputSender.shared.linked ? 1 : 0
        inp.streaming = (r.lastFrameAt > 0 && now - r.lastFrameAt < 1.5) ? 1 : 0
        inp.width = Int32(r.currentSize.0)
        inp.height = Int32(r.currentSize.1)
        inp.hdr = r.hdr ? 1 : 0
        inp.fps = Float(r.lastFps)
        inp.mbps = Float(r.lastMbps)
        if let p = app.freshPhone {
            inp.pingMs = Float(p.rttMs)
            inp.lossPct = Float(p.lossPercent)
            inp.hostMs = Float(p.hostLatencyMs)
        }
        inp.fullscreen = isFullscreen ? 1 : 0
        inp.hudPref = hudPref ? 1 : 0
        inp.muted = app.audio.muted ? 1 : 0
        inp.volume = app.audio.volume
        if let c = phoneConfig {
            inp.haveConfig = 1
            inp.cfgWidth = Int32(c.width); inp.cfgHeight = Int32(c.height)
            inp.cfgFps = Int32(c.fps); inp.cfgKbps = Int32(c.bitrateKbps)
            inp.model = Int32(c.model); inp.sizeInch = Int32(c.sizeInch)
        }
        inp.split = Int32(split)
        inp.splitWidth = Int32(splitPx.0)
        inp.splitHeight = Int32(splitPx.1)
        inp.restartPhase = Int32(restartPhase)
        sl_host_update(&inp, now)

        var act = SLAction()
        while sl_host_next_action(&act) != 0 { perform(act, now) }
        updateOverlay(now)
        updateChrome(inp)
    }

    /// Hands the same numbers to Selucid's own glass controls and menu bar
    private func updateChrome(_ inp: SLHostInput) {
        let m = app.chromeModel
        var live = LiveStats()
        live.phoneLinked = inp.phoneLinked != 0
        live.phoneV2 = live.phoneLinked && InputSender.shared.v2
        live.streaming = inp.streaming != 0
        live.phoneStreaming = live.phoneLinked && phoneConfig?.streaming == true
        live.width = Int(inp.width); live.height = Int(inp.height); live.hdr = inp.hdr != 0
        live.fps = Int(inp.fps); live.mbps = Double(inp.mbps)
        if let p = app.freshPhone {
            live.hasPhone = true
            live.pingMs = p.rttMs; live.pingVarMs = p.rttVarMs
            live.hostMs = p.hostLatencyMs; live.lossPct = p.lossPercent
            live.hostMinMs = p.hostMinMs ?? -1; live.hostMaxMs = p.hostMaxMs ?? -1
            live.received = p.received; live.lost = p.lost
        }
        let r = app.receiver!
        live.codec = r.codec
        live.frameKB = Double(r.lastFrameBytes) / 1000
        live.gapMs = r.lastGapMs
        live.audioMs = app.audio.muted ? -1 : app.audio.bufferedMs
        m.update(live: live)

        var rules = SLRules()
        sl_host_rules(&rules)
        var st = HostState()
        st.fullscreen = inp.fullscreen != 0
        st.hudOn = rules.hudOn != 0
        st.muted = inp.muted != 0
        st.haveConfig = inp.haveConfig != 0
        st.width = Int(inp.cfgWidth); st.height = Int(inp.cfgHeight)
        st.fps = Int(inp.cfgFps); st.kbps = Int(inp.cfgKbps); st.split = Int(inp.split)
        st.model = Int(inp.model); st.sizeInch = Int(inp.sizeInch)
        st.splitAllowed = rules.splitAllowed != 0
        st.splitWidth = Int(inp.splitWidth); st.splitHeight = Int(inp.splitHeight)
        st.restartPhase = Int(inp.restartPhase)
        m.update(state: st)
        if !m.volumeDragging && m.volume != inp.volume { m.volume = inp.volume }
    }

    /// The title bar is gone, so the way back out is shown for a moment when control starts
    func showCaptureHint() { captureHintUntil = CACurrentMediaTime() + 4 }

    // MARK: actions approved by the host

    private func perform(_ a: SLAction, _ now: Double) {
        switch Int(a.type) {
        case Int(SL_ACT_FULLSCREEN):
            if (a.a != 0) != isFullscreen { app.window.toggleFullScreen(nil) }
            done(a.cardId)
        case Int(SL_ACT_STATUSBAR):
            hudPref = a.a != 0
            UserDefaults.standard.set(hudPref, forKey: "hudOn")
            updateHudWanted()
            done(a.cardId)
        case Int(SL_ACT_MUTE):
            app.audio.setMuted(a.a != 0)
            done(a.cardId)
        case Int(SL_ACT_VOLUME):
            app.audio.volume = a.f
            done(a.cardId)
        case Int(SL_ACT_STREAM):
            // split screen turned on: the pointer gets out by the right by itself (a newer phone app only)
            if a.e != 0, split == 0, InputSender.shared.v2 { MouseAuto.shared.openRightForSplit() }
            // (the phone saves the split mode with the rest, so that it starts like this the next time too)
            InputSender.shared.sendSplit(mode: Int(a.e), width: splitPx.0, height: splitPx.1)
            InputSender.shared.sendApply(width: Int(a.a), height: Int(a.b), fps: Int(a.c), bitrateKbps: Int(a.d))
            restartCard = a.cardId
            restartPhase = 1
            restartAt = now; phaseAt = now
            pendingSplit = Int(a.e)
            app.restartBegan(split: pendingSplit)
        default:
            break
        }
    }

    /// The phone saved settings changed in the gear panel; if a stream was running it restarts now.
    func settingsApplied(count: Int, restarted: Bool) {
        let now = CACurrentMediaTime()
        if restarted {
            restartCard = 0
            restartPhase = 1
            restartAt = now; phaseAt = now
            pendingSplit = split
            app.chrome.closePanel()
            app.restartBegan(split: nil)
        } else {
            settingsNotice = Notice(id: "settings", symbol: "checkmark", text: T("Soras 설정 %@개 적용", "\(count)"))
            settingsNoticeUntil = now + 4
        }
    }

    /// The power button, after "yes": the phone stops streaming and quits the session on the PC.
    func endSession() {
        guard InputSender.shared.linked else { say(T("스마트폰이 USB로 연결되어 있지 않습니다"), ok: false); return }
        InputSender.shared.sendEndSession()
        endingSince = CACurrentMediaTime()
    }

    /// The phone's answer (see InputSender.onEndResult)
    func endResult(_ code: Int) {
        switch code {
        case 1: if endingSince == 0 { endingSince = CACurrentMediaTime() }   // on its way; the result follows
        case 2: endingSince = 0; say(T("세션을 종료했습니다"), ok: true)
        case 3: endingSince = 0; say(T("스트리밍은 끝났지만 PC의 세션 종료는 확인하지 못했습니다"), ok: false)
        default: endingSince = 0; say(T("종료할 세션이 없습니다"), ok: false)
        }
    }

    /// A line in the notice at the bottom left, for a few seconds
    func tell(_ text: String, ok: Bool) { say(text, ok: ok) }

    private func say(_ text: String, ok: Bool) {
        settingsNotice = Notice(id: "settings", symbol: ok ? "checkmark" : "xmark", text: text)
        settingsNoticeUntil = CACurrentMediaTime() + 5
    }

    private func done(_ id: UInt32) { if id != 0 { sl_host_card_status(id, 2, 0) } }

    /// Stream restart: the old stream stops (no frames), then the new one starts sending again.
    private func followRestart(_ now: Double) {
        guard restartPhase != 0 else { return }
        let last = app.receiver.lastFrameAt
        if restartPhase == 1 {
            if now - last > 0.8 { restartPhase = 2; phaseAt = now }
            else if now - restartAt > 10 { endRestart(ok: false) }
        } else {
            if last > phaseAt + 0.05 { endRestart(ok: true) }
            else if now - restartAt > 40 { endRestart(ok: false) }
        }
    }

    private func endRestart(ok: Bool) {
        if ok {
            split = phoneConfig?.v2 == true ? (phoneConfig?.split ?? pendingSplit) : pendingSplit
            // (with the glass, the picture comes in where it belongs; without it the window is put there)
            if !app.restartEnded(ok: true, split: split), split != 0 { placeSplitWindow() }
        } else {
            _ = app.restartEnded(ok: false, split: split)
        }
        if restartCard != 0 {
            sl_host_card_status(restartCard, ok ? 2 : 3, ok ? 0 : 5)
        } else {   // restart after saving the phone app's settings
            settingsNotice = Notice(id: "settings", symbol: ok ? "checkmark" : "xmark",
                                    text: ok ? T("Soras 설정 저장 · 세션 재시작 완료") : T("세션 재시작 실패 (시간 초과)"))
            settingsNoticeUntil = CACurrentMediaTime() + 5
        }
        restartPhase = 0
        restartCard = 0
    }

    // MARK: split screen

    /// Half of the screen between the menu bar/notch and the Dock (the Dock's real height,
    /// or nothing if it hides itself), measured while Selucid is a normal window.
    private func updateSplitSize() {
        guard let w = window, !isFullscreen, let scr = w.screen ?? NSScreen.main else { return }
        splitPx = PanelLink.splitPixels(on: scr)
        if splitPx != toldSplitPx, InputSender.shared.v2 {
            toldSplitPx = splitPx
            InputSender.shared.sendSplit(mode: 255, width: splitPx.0, height: splitPx.1)
        }
    }
    private var toldSplitPx = (0, 0)

    /// Where a split picture's window goes: the left half of the screen between the menu bar and the Dock
    static func splitFrame(on scr: NSScreen) -> NSRect {
        let vf = scr.visibleFrame
        return NSRect(x: vf.minX, y: vf.minY, width: (vf.width / 2).rounded(.down), height: vf.height)
    }
    /// The pixels of that half
    static func splitPixels(on scr: NSScreen) -> (Int, Int) {
        let content = NSWindow.contentRect(forFrameRect: splitFrame(on: scr), styleMask: VideoWindow.normalStyle)
        let s = scr.backingScaleFactor
        return (Int(content.width * s) / 2 * 2, Int(content.height * s) / 2 * 2)
    }

    private func placeSplitWindow() {
        guard let w = window else { return }
        let place = { [weak self] in
            guard let self, let w = self.window, let scr = w.screen ?? NSScreen.main else { return }
            w.setFrame(PanelLink.splitFrame(on: scr), display: true, animate: false)
        }
        if w.covering {
            w.toggleFullScreen(nil); place()
        } else if w.styleMask.contains(.fullScreen) {
            w.toggleFullScreen(nil)   // macOS animates out of full screen first
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: place)
        } else {
            place()
        }
    }

    // MARK: stream status display

    /// Split beside the notch it needs the notch strip, which only the covering kind of full screen has
    private func updateHudWanted() {
        app.view.hudWanted = hudPref && app.chromeModel.hud.position == 0
        (app.window as? VideoWindow)?.reconsiderFullScreen()
    }

    // MARK: overlay

    private func updateOverlay(_ now: Double) {
        var pv = SLPreview()
        sl_host_preview(&pv)
        let connected = pv.connected != 0
        if connected != panelWasConnected {
            if !connected { panelLeftAt = now }
            panelWasConnected = connected
        }
        var lines: [Notice] = []
        if app.input.captured && now < captureHintUntil {
            lines.append(Notice(id: "hint", symbol: "keyboard", text: T("Ctrl+Opt 조작 해제")))
        }
        if !connected && now - panelLeftAt < 5 {
            lines.append(Notice(id: "left", symbol: "wifi.slash", text: T("원격 패널 연결 끊김")))
        }
        if connected && pv.dirty != 0 {
            let what = pv.split == 1 ? T("화면 분할 (원본)") : pv.split == 2 ? T("화면 분할 (50%)") : "\(pv.width)×\(pv.height)"
            lines.append(Notice(id: "pick", symbol: "hand.point.up.left", text: T("원격 패널에서 고르는 중: %@ · %@ FPS · %@ Mbps", "\(what)", "\(pv.fps)", "\(pv.kbps / 1000)")))
        }
        if endingSince != 0 && now - endingSince > 20 {
            endingSince = 0
            say(T("세션 종료를 확인하지 못했습니다 (시간 초과)"), ok: false)
        }
        if endingSince != 0 {
            lines.append(Notice(id: "settings", symbol: "power", text: T("세션 종료 중…")))
        } else if restartPhase != 0 && restartCard == 0 {
            lines.append(Notice(id: "settings", symbol: "arrow.triangle.2.circlepath",
                                text: restartPhase == 1 ? T("Soras 설정 저장 · 세션 종료 중…") : T("Soras 설정 저장 · 다시 연결 중…")))
        } else if let n = settingsNotice, now < settingsNoticeUntil {
            lines.append(n)
        }
        // one line per kind of request (the newest), oldest first
        var newest: [UInt32: SLCard] = [:]
        for i in 0..<sl_host_card_count() {
            var c = SLCard()
            guard sl_host_card_at(i, &c) != 0 else { continue }
            if let old = newest[c.type], old.id > c.id { continue }
            newest[c.type] = c
        }
        for c in newest.values.sorted(by: { $0.id < $1.id }) { lines.append(PanelLink.notice(c)) }
        if app.chromeModel.notices != lines { app.chromeModel.notices = lines }
    }

    /// What a request card says: just the content, with a small sign for how it went
    static func notice(_ c: SLCard) -> Notice {
        let what: String
        switch c.type {
        case 1: what = c.a != 0 ? T("전체화면 켜기") : T("전체화면 끄기")
        case 2: what = c.a != 0 ? T("스트리밍 상태 표시 켜기") : T("스트리밍 상태 표시 끄기")
        case 3: what = c.a != 0 ? T("음소거") : T("음소거 해제")
        case 4: what = T("볼륨 %@%%", "\(c.a)")
        case 5: what = "\(c.a)×\(c.b) · \(c.c) FPS · \(c.d / 1000) Mbps"
        default: what = "?"
        }
        let notes = ["", T(" (변경 없음)"), T(" (재시작 중이라 거절)"), T(" (규칙상 불가)"), T(" (스마트폰 연결 없음)"), T(" (시간 초과)")]
        let note = Int(c.note) < notes.count ? notes[Int(c.note)] : ""
        let id = "card\(c.type)"
        switch c.status {
        case 1: return Notice(id: id, symbol: "arrow.triangle.2.circlepath", text: what + T(" 적용 중…"))
        case 2: return Notice(id: id, symbol: "checkmark", text: what + note)
        case 3: return Notice(id: id, symbol: "xmark", text: what + T(" 실패") + note)
        default: return Notice(id: id, symbol: "clock", text: what)
        }
    }
}
