// Selucid: the scrcpy side. scrcpy (https://github.com/Genymobile/scrcpy, Apache-2.0) shows and
// controls an Android phone over adb, with nothing to install on the phone. It is a program for the
// terminal: everything is said on its command line. Here it gets a window in Selucid's glass instead:
// the phone that is connected, one button to start, and its options as switches and lists.
//
// This file: the options, what is known about the phone, and the screen before the mirror starts.
//   scrcpy_link.swift    the connection to scrcpy's server on the phone (video, sound, control)
//   scrcpy_mirror.swift  the window, the mirrored picture in it and the glass controls over it
//
// The server on the phone is scrcpy's own, unchanged (Contents/Resources/scrcpy-server, put there by
// build.sh). What shows its picture is Selucid itself, so that the mirror is this window and not
// another program's.

import AppKit
import AVFoundation
import SwiftUI

// MARK: - Options

/// What the switches and lists stand for. Each one is a scrcpy option; a value that is scrcpy's own
/// default adds nothing to the command.
struct ScrcpyOptions: Codable, Equatable {
    /// "" = whichever phone is connected
    var serial = ""
    var wireless = false
    var address = ""

    /// No picture and no sound: only this Mac's keyboard and mouse go to the phone
    var inputOnly = false
    var camera = false
    var cameraFacing = "back"
    var maxSize = 0
    var bitRate = 8
    var maxFps = 0
    var videoCodec = "h264"
    var newDisplay = false
    var displaySize = ""
    var flex = false
    var startApp = ""

    var audio = true
    var audioSource = "output"
    var audioDup = false

    var control = true
    /// "" (scrcpy's own choice), "sdk", "uhid", "disabled"
    var keyboard = ""
    var mouse = ""
    var clipboard = true

    var screenOff = false
    var stayAwake = false
    var noPowerOn = false
    var powerOffOnClose = false
    var showTouches = false

    var alwaysOnTop = false
    var fullscreen = false
    /// Which full screen: "cover" (a borderless window over the whole display) or "macos" (macOS's own, in a Space of its own)
    var fullscreenStyle = "cover"
    var noScreensaver = false

    var record = false
    var recordFormat = "mp4"
    /// More options for the server, as "key=value"
    var extra = ""

    private static let key = "scrcpy.options"

    /// Saved options over the defaults, so an option added later does not throw the saved ones away
    static func load() -> ScrcpyOptions {
        func object(_ d: Data?) -> [String: Any] {
            (d.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] ?? [:]
        }
        let merged = object(try? JSONEncoder().encode(ScrcpyOptions()))
            .merging(object(UserDefaults.standard.data(forKey: key))) { _, saved in saved }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              var o = try? JSONDecoder().decode(ScrcpyOptions.self, from: data) else { return ScrcpyOptions() }
        // choices of the first version that are gone (they needed scrcpy's own program)
        if o.keyboard == "aoa" { o.keyboard = "uhid" }
        if o.mouse == "aoa" { o.mouse = "uhid" }
        if o.recordFormat != "mov" { o.recordFormat = "mp4" }
        if o.extra.hasPrefix("-") { o.extra = "" }
        return o
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// Where recordings go
    static let recordFolder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Soras", isDirectory: true)

    // What a run is made of
    var hasVideo: Bool { !inputOnly }
    var hasAudio: Bool { !inputOnly && audio }
    /// A camera is only looked at: nothing of the phone's screen to control
    var hasControl: Bool { inputOnly || (!camera && control) }
    var screenShown: Bool { hasVideo && !camera }
    /// "sdk" (Android is told which key), "uhid" (the phone sees a keyboard that was plugged in) or "disabled"
    var keyboardMode: String {
        guard hasControl, keyboard != "disabled" else { return "disabled" }
        if inputOnly { return keyboard == "sdk" ? "sdk" : "uhid" }
        return keyboard == "uhid" ? "uhid" : "sdk"
    }
    /// "sdk" (a click is a touch at that place of the picture), "uhid" (the phone sees a mouse) or "disabled"
    var mouseMode: String {
        guard hasControl, mouse != "disabled" else { return "disabled" }
        if inputOnly { return "uhid" }
        return mouse == "uhid" ? "uhid" : "sdk"
    }

    /// What scrcpy's server on the phone is told ("key=value"), besides what the link itself adds
    func serverArgs() -> [String] {
        var a: [String] = []
        if hasVideo {
            if camera {
                a.append("video_source=camera")
                a.append("camera_facing=\(cameraFacing)")
            }
            if maxSize > 0 { a.append("max_size=\(maxSize)") }
            if bitRate != 8 { a.append("video_bit_rate=\(bitRate * 1_000_000)") }
            if maxFps > 0 { a.append("max_fps=\(maxFps)") }
            if videoCodec != "h264" { a.append("video_codec=\(videoCodec)") }
            if !camera && newDisplay {
                a.append("new_display=" + displaySize.trimmingCharacters(in: .whitespaces))
                if flex { a.append("flex_display=true") }
            }
        }
        if hasAudio {
            // uncompressed: nothing to decode on the Mac, and a cable carries it easily
            a.append("audio_codec=raw")
            if audioSource != "output" { a.append("audio_source=\(audioSource)") }
            if audioSource == "playback" && audioDup { a.append("audio_dup=true") }
        }
        if hasControl {
            if !clipboard { a.append("clipboard_autosync=false") }
            if stayAwake { a.append("stay_awake=true") }
            if powerOffOnClose { a.append("power_off_on_close=true") }
            if showTouches { a.append("show_touches=true") }
        }
        if !camera && noPowerOn { a.append("power_on=false") }
        a += Self.words(extra).filter { $0.contains("=") && !$0.hasPrefix("-") }
        return a
    }

    /// The same, as it would be typed in a terminal for scrcpy's own program
    func arguments() -> [String] {
        var a: [String] = []
        let addr = address.trimmingCharacters(in: .whitespaces)
        if wireless && !addr.isEmpty {
            a.append("--tcpip=\(addr)")
        } else {
            if !serial.isEmpty { a.append("--serial=\(serial)") }
            if wireless { a.append("--tcpip") }
        }
        if inputOnly {
            a += ["--no-video", "--no-audio"]
            if keyboardMode != "disabled" { a.append("--keyboard=\(keyboardMode)") }
            if mouseMode != "disabled" { a.append("--mouse=uhid") }
        } else {
            if camera {
                a.append("--video-source=camera")
                a.append("--camera-facing=\(cameraFacing)")
            }
            if maxSize > 0 { a.append("--max-size=\(maxSize)") }
            if bitRate != 8 { a.append("--video-bit-rate=\(bitRate)M") }
            if maxFps > 0 { a.append("--max-fps=\(maxFps)") }
            if videoCodec != "h264" { a.append("--video-codec=\(videoCodec)") }
            if !camera {
                if newDisplay {
                    let size = displaySize.trimmingCharacters(in: .whitespaces)
                    a.append(size.isEmpty ? "--new-display" : "--new-display=\(size)")
                    if flex { a.append("--flex-display") }
                }
                let app = startApp.trimmingCharacters(in: .whitespaces)
                if !app.isEmpty && control { a.append("--start-app=\(app)") }
            }
            if !audio {
                a.append("--no-audio")
            } else {
                if audioSource != "output" { a.append("--audio-source=\(audioSource)") }
                if audioSource == "playback" && audioDup { a.append("--audio-dup") }
            }
            if !camera {
                if !control {
                    a.append("--no-control")
                } else {
                    if !keyboard.isEmpty { a.append("--keyboard=\(keyboard)") }
                    if !mouse.isEmpty { a.append("--mouse=\(mouse)") }
                }
            }
            if alwaysOnTop { a.append("--always-on-top") }
            if fullscreen { a.append("--fullscreen") }
            if noScreensaver { a.append("--disable-screensaver") }
            if record { a.append(T("--record=scrcpy-날짜-시각.%@", "\(recordFormat)")) }
        }
        if hasControl {
            if !clipboard { a.append("--no-clipboard-autosync") }
            if screenOff { a.append("--turn-screen-off") }
            if stayAwake { a.append("--stay-awake") }
            if powerOffOnClose { a.append("--power-off-on-close") }
            if showTouches { a.append("--show-touches") }
        }
        if !camera && noPowerOn { a.append("--no-power-on") }
        return a
    }

    func commandLine() -> String {
        (["scrcpy"] + arguments()).map { w in
            w.contains(where: { " \t\"'\\$&|;<>()*?".contains($0) }) ? "'" + w.replacingOccurrences(of: "'", with: "'\\''") + "'" : w
        }.joined(separator: " ")
    }

    /// Splits typed options the way a shell would: blanks part the words, quotes keep them together
    static func words(_ text: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character? = nil, any = false
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch; any = true
            } else if ch == " " || ch == "\t" || ch == "\n" {
                if any || !cur.isEmpty { out.append(cur) }
                cur = ""; any = false
            } else {
                cur.append(ch)
            }
        }
        if any || !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// One line of "adb devices -l"
struct AndroidDevice: Identifiable, Equatable {
    var serial: String
    /// "device" (ready), "unauthorized" (the phone has not allowed this Mac yet), "offline" …
    var state: String
    var model: String
    var id: String { serial }
    var ready: Bool { state == "device" }
    /// Over the network rather than over USB (its "serial" is an address then)
    var wireless: Bool { serial.contains(":") || serial.contains("._adb") }
    var name: String { model.isEmpty ? serial : model.replacingOccurrences(of: "_", with: " ") }
}

// MARK: - Model

final class ScrcpyModel: ObservableObject {
    enum Phase: Equatable { case idle, starting, running, stopping }
    /// What the window is: the screen with the options, the mirrored picture, or (no picture) the pad
    /// that takes the keyboard and the mouse
    enum Stage: Equatable { case setup, mirror, pad }
    /// The options screen while the window turns into something else: nothing on it, or all black
    enum Cover: Equatable { case none, plain, black }

    @Published var o = ScrcpyOptions.load() { didSet { if o != oldValue { o.save() } } }
    /// Option sets saved under a name (the phone they are used with is not part of them)
    @Published private(set) var presets: [ScrcpyPreset] = ScrcpyPreset.load()
    @Published var devices: [AndroidDevice] = []
    /// adb answered at least once (before that "no phone" is not known yet)
    @Published var looked = false
    @Published var phase = Phase.idle
    @Published private(set) var stage = Stage.setup
    @Published var cover = Cover.plain
    /// Why the last run ended, when it did not end well
    @Published var problem = ""
    /// What adb and the server said, the last lines of it
    @Published var log: [String] = []
    /// The phone as scrcpy's server on it reports it ("samsung SM-F976N (Android 17)")
    @Published var running = ""
    @Published var lastRecording: URL?

    // what is known about the chosen phone (shown before the start and in the pill's first panel)
    /// "USB 2.0 (High Speed) · 480 Mbps"; "" = not known / not on USB
    @Published var usb = ""
    /// An Android phone on the cable that adb cannot use (USB debugging off), when no phone is ready
    @Published var usbPhone: PhoneFacts.UsbAndroid?
    /// The screen that is on: "2520×1080 · 120 Hz · 450 dpi"
    @Published var screen = ""

    // the run
    @Published private(set) var videoSize = CGSize.zero
    @Published private(set) var fps = 0
    @Published private(set) var mbps = 0.0
    @Published private(set) var codec = ""
    @Published private(set) var hasSound = false
    @Published private(set) var recording = false
    /// The options this run was started with (what is changed after that needs a new start)
    @Published private(set) var started: ScrcpyOptions?
    @Published private(set) var reconnecting = false
    /// The keyboard and the mouse belong to the phone right now (UHID mouse, or the pad)
    @Published var captured = false
    @Published var notices: [Notice] = []
    @Published var muted = UserDefaults.standard.bool(forKey: "scrcpy.muted") {
        didSet { UserDefaults.standard.set(muted, forKey: "scrcpy.muted"); link?.player.muted = muted }
    }
    @Published var volume: Float = (UserDefaults.standard.object(forKey: "scrcpy.volume") as? Float) ?? 1 {
        didSet { link?.player.volume = volume }
    }
    func keepVolume() { UserDefaults.standard.set(volume, forKey: "scrcpy.volume") }

    // MARK: presets

    /// The options as a preset keeps them: without the phone
    private static func withoutPhone(_ o: ScrcpyOptions) -> ScrcpyOptions {
        var p = o
        p.serial = ""; p.wireless = false; p.address = ""
        return p
    }
    /// The current options under that name (a preset of the same name is replaced)
    func savePreset(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let p = ScrcpyPreset(name: n, options: Self.withoutPhone(o))
        if let i = presets.firstIndex(where: { $0.name == n }) { presets[i] = p } else { presets.append(p) }
        ScrcpyPreset.save(presets)
    }
    /// Its options, with the phone that is chosen now
    func applyPreset(_ p: ScrcpyPreset) {
        var n = p.options
        n.serial = o.serial; n.wireless = o.wireless; n.address = o.address
        o = n
    }
    func deletePreset(_ p: ScrcpyPreset) {
        presets.removeAll { $0.id == p.id }
        ScrcpyPreset.save(presets)
    }
    /// The options now are this preset's
    func isCurrent(_ p: ScrcpyPreset) -> Bool { Self.withoutPhone(o) == p.options }

    /// The picture is drawn here (the mirror view puts it on screen)
    let videoLayer = AVSampleBufferDisplayLayer()
    private(set) var link: ScrcpyLink?
    /// The window follows these
    var onStage: (Stage) -> Void = { _ in }
    /// The picture's shape changed while mirroring (the phone was turned)
    var onVideoSize: (CGSize, Bool) -> Void = { _, _ in }
    var onDevices: () -> Void = {}

    private var timer: Timer?
    private var asking = false
    private var looks = 0
    private var meter: Timer?
    private var meteredAt = 0.0
    private var lastClipboard = NSPasteboard.general.changeCount
    private var awake: NSObjectProtocol?

    static let version = ScrcpyLink.version
    static let source = URL(string: "https://github.com/Genymobile/scrcpy")!

    init() {
        videoLayer.videoGravity = .resize
        // the server on the phone ends when its connections do; they must not outlive the app
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.link?.stopNow()
        }
    }

    // MARK: phones

    /// Looks for phones (while the first screen or the scrcpy window is up)
    func watch(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        look()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func look() {
        guard !asking, Adb.path != nil else { if !looked { looked = true }; return }
        asking = true
        looks += 1
        let wantScreen = looks % 2 == 1
        let chosen = o.serial
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Adb.run(["devices", "-l"], timeout: 8)
            let found = Self.parse(r.out)
            let dev = chosen.isEmpty ? found.first { $0.ready } : found.first { $0.serial == chosen && $0.ready }
            var usb = "", screen: String?
            // no phone adb can use: is one on the cable all the same (debugging off on it)?
            let onCable = dev == nil ? PhoneFacts.usbAndroid() : nil
            if let d = dev {
                if !d.wireless { usb = PhoneFacts.usbLink(serial: d.serial) ?? "" }
                if wantScreen { screen = PhoneFacts.screen(serial: d.serial) ?? "" }
            } else {
                screen = ""
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                if !self.looked { self.looked = true }
                if self.devices != found { self.devices = found; self.onDevices() }
                if self.usb != usb { self.usb = usb }
                if self.usbPhone != onCable { self.usbPhone = onCable }
                if let s = screen, self.screen != s { self.screen = s }
            }
        }
    }

    static func parse(_ text: String) -> [AndroidDevice] {
        let lines = text.split(separator: "\n")
        guard let head = lines.firstIndex(where: { $0.hasPrefix("List of devices") }) else { return [] }
        return lines[(head + 1)...].compactMap { line in
            let w = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard w.count >= 2, !w[0].hasPrefix("*") else { return nil }
            let model = w.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? ""
            return AndroidDevice(serial: w[0], state: w[1], model: model)
        }
    }

    /// The phone the start button is about: the chosen one, or the first that is ready
    var device: AndroidDevice? {
        if !o.serial.isEmpty { return devices.first { $0.serial == o.serial } }
        return devices.first { $0.ready } ?? devices.first
    }

    /// Connecting to an address that was typed in needs no phone in the list
    var byAddress: Bool { o.wireless && !o.address.trimmingCharacters(in: .whitespaces).isEmpty }
    var canStart: Bool { phase == .idle && (byAddress || device?.ready == true) }
    /// The options were changed since this run began
    /// An option that needs a new connection was changed (the full screen style does not: it is used when the window goes full screen)
    var changed: Bool {
        guard var s = started else { return false }
        s.fullscreenStyle = o.fullscreenStyle
        return s != o
    }

    // MARK: the run

    func start() {
        guard phase == .idle else { return }
        guard byAddress || device?.ready == true else { return }
        problem = ""
        log = []; running = ""
        fps = 0; mbps = 0; codec = ""; videoSize = .zero
        let opt = o
        var plan = ScrcpyLink.Plan()
        plan.serial = device?.serial ?? ""
        plan.video = opt.hasVideo; plan.audio = opt.hasAudio; plan.control = opt.hasControl
        plan.serverArgs = opt.serverArgs()
        if byAddress {
            plan.address = opt.address.trimmingCharacters(in: .whitespaces)
        } else if opt.wireless, device?.wireless == false {
            plan.toWireless = true
        }
        if opt.record && opt.hasVideo {
            try? FileManager.default.createDirectory(at: ScrcpyOptions.recordFolder, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
            plan.recordTo = ScrcpyOptions.recordFolder.appendingPathComponent("scrcpy-\(f.string(from: Date())).\(opt.recordFormat)")
        }
        let l = ScrcpyLink(plan: plan, layer: videoLayer)
        l.player.volume = volume; l.player.muted = muted
        l.onLog = { [weak self, weak l] line in
            guard let self, self.link === l else { return }
            self.say(line)
            if let r = line.range(of: "INFO: Device: ") {
                // "[samsung] samsung SM-F976N (Android 17)": the maker is there twice
                var name = String(line[r.upperBound...])
                if let b = name.range(of: #"^\[[^\]]*\] "#, options: .regularExpression) { name.removeSubrange(b) }
                self.running = name
            }
        }
        l.onUp = { [weak self, weak l] name in
            guard let self, let l, self.link === l else { return }
            if self.running.isEmpty { self.running = name }
            self.greet(opt)
            if !opt.hasVideo { self.nowRunning(.pad) }
        }
        l.onSize = { [weak self, weak l] w, h, own in
            guard let self, let l, self.link === l else { return }
            let size = CGSize(width: w, height: h)
            self.videoSize = size
            self.codec = l.codecName
            if self.phase == .starting { self.nowRunning(.mirror) } else { self.onVideoSize(size, own) }
        }
        l.onEnd = { [weak self, weak l] why in
            guard let self, self.link === l else { return }
            self.ended(why)
        }
        l.onClipboard = { [weak self] text in
            guard let self, self.started?.clipboard == true else { return }
            let pb = NSPasteboard.general
            pb.clearContents(); pb.setString(text, forType: .string)
            self.lastClipboard = pb.changeCount
        }
        l.onNote = { [weak self] text in self?.note(text, symbol: "info.circle.fill") }
        l.onRecorded = { [weak self] file in
            guard let self else { return }
            self.recording = false
            if let file { self.lastRecording = file; self.note(T("녹화를 저장했습니다: ") + file.lastPathComponent, symbol: "record.circle") }
        }
        link = l
        started = opt
        hasSound = opt.hasAudio
        recording = plan.recordTo != nil
        phase = .starting
        l.start()
        meteredAt = CACurrentMediaTime()
        meter?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.measure() }
        RunLoop.main.add(t, forMode: .common)
        meter = t
    }

    /// The first things said to the phone once the control connection is there
    private func greet(_ opt: ScrcpyOptions) {
        guard opt.hasControl, let l = link else { return }
        if opt.keyboardMode == "uhid" { l.send(Ctl.uhidCreate(id: Ctl.keyboardId, descriptor: Ctl.keyboardDescriptor)) }
        if opt.mouseMode == "uhid" { l.send(Ctl.uhidCreate(id: Ctl.mouseId, descriptor: Ctl.mouseDescriptor)) }
        let app = opt.startApp.trimmingCharacters(in: .whitespaces)
        if opt.screenShown, !app.isEmpty { l.send(Ctl.startApp(app)) }
        if opt.screenOff { l.send(Ctl.displayPower(false)) }
        if opt.clipboard { syncClipboard(force: true) }
    }

    private func nowRunning(_ s: Stage) {
        phase = .running
        if started?.noScreensaver == true, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "scrcpy mirroring")
        }
        let again = reconnecting
        reconnecting = false
        if stage != s { stage = s; onStage(s) }
        else if again, s == .mirror { onVideoSize(videoSize, false) }
    }

    func stop() {
        guard let l = link, phase == .starting || phase == .running else { return }
        phase = .stopping
        l.stop()
    }

    /// Ends the run and starts it again with the options as they are now; the window stays as it is
    func restart() {
        guard phase == .running, link != nil else { return }
        reconnecting = true
        stop()
    }

    private func ended(_ why: String) {
        meter?.invalidate(); meter = nil
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        link = nil
        fps = 0; mbps = 0
        captured = false
        phase = .idle
        if reconnecting && why.isEmpty && canStart {
            // same kind of window again: it only waits for the new picture
            if (o.hasVideo ? Stage.mirror : .pad) == stage { start(); return }
        }
        reconnecting = false
        started = nil
        running = ""
        problem = why
        if stage != .setup { stage = .setup; onStage(.setup) }
    }

    private func measure() {
        guard let l = link else { return }
        let now = CACurrentMediaTime()
        let dt = max(now - meteredAt, 0.05); meteredAt = now
        let f = l.frames, b = l.bytes; l.frames = 0; l.bytes = 0
        fps = Int((Double(f) / dt).rounded())
        mbps = Double(b) * 8 / 1e6 / dt
        if codec.isEmpty { codec = l.codecName }
    }

    private func say(_ line: String) {
        log.append(line)
        if log.count > 400 { log.removeFirst(log.count - 400) }
    }

    /// A line of glass at the bottom left that goes again by itself
    func note(_ text: String, symbol: String) {
        let n = Notice(id: UUID().uuidString, symbol: symbol, text: text)
        notices.append(n)
        if notices.count > 4 { notices.removeFirst() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in self?.notices.removeAll { $0.id == n.id } }
    }

    // MARK: to the phone

    var controls: Bool { phase == .running && started?.hasControl == true }
    func send(_ msg: [UInt8]) { link?.send(msg) }
    func tap(_ androidKey: Int) { if controls { send(Ctl.tap(androidKey)) } }

    /// What was copied on the Mac goes to the phone's clipboard (when the window comes to the front)
    func syncClipboard(force: Bool = false) {
        guard controls || force, started?.clipboard == true else { return }
        let pb = NSPasteboard.general
        guard force || pb.changeCount != lastClipboard else { return }
        lastClipboard = pb.changeCount
        if let text = pb.string(forType: .string), !text.isEmpty { send(Ctl.setClipboard(text, paste: false)) }
    }
    /// ⌘V: the Mac's clipboard is put on the phone and pasted there
    func paste() {
        guard controls, let text = NSPasteboard.general.string(forType: .string) else { return }
        lastClipboard = NSPasteboard.general.changeCount
        send(Ctl.setClipboard(text, paste: true))
    }

    /// A file dropped on the picture: an app is installed, anything else goes to the phone's Download folder
    func take(files: [URL]) {
        guard phase == .running, let serial = link?.serial else { return }
        for file in files {
            let apk = file.pathExtension.lowercased() == "apk"
            note((apk ? T("설치하는 중: ") : T("보내는 중: ")) + file.lastPathComponent, symbol: "arrow.down.circle")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let r = apk ? Adb.run(["-s", serial, "install", "-r", file.path], timeout: 300)
                            : Adb.run(["-s", serial, "push", file.path, "/sdcard/Download/"], timeout: 600)
                let ok = r.ok && !r.out.contains("Failure")
                DispatchQueue.main.async {
                    self?.note(ok ? (apk ? T("설치했습니다: ") : T("휴대폰의 Download 폴더로 보냈습니다: ")) + file.lastPathComponent
                                  : (apk ? T("설치하지 못했습니다: ") : T("보내지 못했습니다: ")) + file.lastPathComponent,
                               symbol: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                }
            }
        }
    }

    // MARK: text

    /// The line under the phone's name on the pill
    var summary: String {
        if reconnecting || phase == .starting { return T("다시 연결하는 중…") }
        guard phase == .running else { return T("종료하는 중…") }
        if stage == .pad { return captured ? T("입력 전용 · 조작 중") : T("입력 전용") }
        guard videoSize != .zero else { return T("영상 기다리는 중…") }
        return "\(Int(videoSize.width))×\(Int(videoSize.height)) · \(fps) fps"
    }
    /// The status text at its widest (three-digit fps): the pill keeps that much room
    var summaryWidest: String {
        guard phase == .running, !reconnecting, stage != .pad, videoSize != .zero else { return summary }
        return "\(Int(videoSize.width))×\(Int(videoSize.height)) · 888 fps"
    }
    var shortWidest: String { phase == .running && !reconnecting && stage != .pad ? "888 fps" : shortSummary }
    var shortSummary: String {
        if reconnecting || phase != .running { return "…" }
        return stage == .pad ? T("입력") : "\(fps) fps"
    }
    var dotColor: Color {
        if reconnecting || phase != .running { return .yellow }
        return .green
    }
    /// How the phone is reached
    var linkText: String {
        guard let serial = link?.serial ?? device?.serial else { return "" }
        let wireless = serial.contains(":") || serial.contains("._adb")
        return (wireless ? T("무선 · ") : "USB · ") + serial
    }
}

// MARK: - The options (used on the screen before the start, and inside the pill while mirroring)

enum ScrcpyTab: String, CaseIterable, Identifiable {
    case video, audio, control, device, window, record, more, keys
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: return T("화면")
        case .audio: return T("소리")
        case .control: return T("조작")
        case .device: return T("기기")
        case .window: return T("창")
        case .record: return T("녹화")
        case .more: return T("고급")
        case .keys: return T("단축키")
        }
    }
    var symbol: String {
        switch self {
        case .video: return "rectangle.on.rectangle"
        case .audio: return "speaker.wave.2.fill"
        case .control: return "cursorarrow.click.2"
        case .device: return "smartphone"
        case .window: return "macwindow"
        case .record: return "record.circle"
        case .more: return "terminal"
        case .keys: return "keyboard"
        }
    }
}

/// Narrow (the pill inside a tall phone-shaped window): an option's control goes under its name
private struct NarrowOptionsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    fileprivate var narrowOptions: Bool {
        get { self[NarrowOptionsKey.self] }
        set { self[NarrowOptionsKey.self] = newValue }
    }
}

/// A named set of options
struct ScrcpyPreset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var options: ScrcpyOptions
    private static let key = "scrcpy.presets"
    static func load() -> [ScrcpyPreset] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ScrcpyPreset].self, from: d)) ?? []
    }
    static func save(_ list: [ScrcpyPreset]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }
}

/// The presets: a button that opens the list (pick one to use it, save the options now under a name)
struct ScrcpyPresetButton: View {
    @ObservedObject var m: ScrcpyModel
    @State private var open = false
    var body: some View {
        SoftButton { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 11, weight: .medium))
                Text(T("프리셋")).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10).frame(height: 24)
        }
        .help(T("옵션 묶음을 저장하고 불러옵니다"))
        .accessibilityLabel(T("프리셋"))
        .popover(isPresented: $open, arrowEdge: .top) { ScrcpyPresetList(m: m) { open = false } }
    }
}

private struct ScrcpyPresetList: View {
    @ObservedObject var m: ScrcpyModel
    var done: () -> Void
    @State private var name = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(T("프리셋")).font(.system(size: 13, weight: .semibold))
            if m.presets.isEmpty {
                Text(T("저장한 프리셋이 없습니다. 지금 옵션에 이름을 붙여 저장해 보세요."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 4) { ForEach(m.presets) { p in row(p) } }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 8) {
                TextField(T("새 프리셋 이름"), text: $name)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
                    .focused($typing)
                    .onSubmit(saveNow)
                Button(T("저장"), action: saveNow)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel(T("지금 옵션을 프리셋으로 저장"))
            }
            Text(m.presets.contains { $0.name == name.trimmingCharacters(in: .whitespaces) }
                 ? T("같은 이름의 프리셋을 지금 옵션으로 바꿉니다.") : T("연결할 기기는 프리셋에 넣지 않습니다."))
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 290)
    }
    private func saveNow() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        m.savePreset(name)
        name = ""
        typing = false
    }
    private func row(_ p: ScrcpyPreset) -> some View {
        let current = m.isCurrent(p)
        return HStack(spacing: 8) {
            Button { m.applyPreset(p); done() } label: {
                HStack(spacing: 8) {
                    Image(systemName: current ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12)).foregroundStyle(current ? Color.accentColor : Color.ink.opacity(0.4))
                    Text(p.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.ink.opacity(current ? 0.12 : 0.05)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(T("이 프리셋의 옵션으로 바꿉니다"))
            .accessibilityLabel(p.name)
            Button { m.deletePreset(p) } label: {
                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(T("삭제"))
            .accessibilityLabel(T("프리셋 삭제") + " " + p.name)
        }
    }
}

/// The row of categories and the options of the one that is picked
struct ScrcpyOptionsPanel: View {
    @ObservedObject var m: ScrcpyModel
    @Binding var tab: ScrcpyTab
    var narrow = false

    var body: some View {
        VStack(spacing: 0) {
            // all the tabs in one line: a little tighter when they do not fit (English is longer), scrolling last
            ViewThatFits(in: .horizontal) {
                tabRow(compact: false)
                tabRow(compact: true)
                ScrollView(.horizontal) { tabRow(compact: true) }.scrollIndicators(.hidden)
            }
            .frame(height: 50)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
            ScrollView(.vertical) {
                VStack(spacing: 0) { rows }
                    .padding(.horizontal, 18).padding(.vertical, 6)
                    .id(tab)
                    .transition(.opacity)
            }
            .frame(maxHeight: .infinity)
        }
        .environment(\.narrowOptions, narrow)
    }

    private func tabRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 0 : 2) {
            ForEach(ScrcpyTab.allCases) { t in
                TabChip(title: t.title, symbol: t.symbol, selected: tab == t, compact: compact) {
                    withAnimation(.easeInOut(duration: 0.16)) { tab = t }
                }
            }
        }
        .padding(.horizontal, compact ? 6 : 10)
        .fixedSize()
    }

    private func toggle(_ value: Binding<Bool>) -> some View {
        Toggle("", isOn: value).toggleStyle(.switch).controlSize(.small).labelsHidden()
    }

    @ViewBuilder private var rows: some View {
        let o = $m.o
        let mirror = !m.o.inputOnly
        let display = mirror && !m.o.camera
        let controls = m.o.hasControl
        switch tab {
        case .video:
            OptionRow(T("모드"), T("입력 전용은 영상과 소리 없이 이 Mac의 키보드와 마우스만 휴대폰으로 보냅니다.")) {
                Choice(o.inputOnly, [(false, T("미러링 (기본)")), (true, T("입력 전용"))])
            }
            OptionRow(T("영상 소스"), enabled: mirror) {
                Choice(o.camera, [(false, T("휴대폰 화면")), (true, T("카메라"))])
            }
            if m.o.camera && mirror {
                OptionRow(T("카메라"), T("카메라 미러링은 Android 12 이상에서 됩니다.")) {
                    Choice(o.cameraFacing, [("back", T("후면")), ("front", T("전면")), ("external", T("외장"))])
                }
            }
            OptionRow(T("최대 크기"), T("긴 쪽의 픽셀 수입니다. 낮출수록 가볍고 빠릅니다."), enabled: mirror) {
                Choice(o.maxSize, [(0, T("제한 없음")), (2560, "2560"), (1920, "1920"), (1600, "1600"), (1280, "1280"), (1024, "1024"), (800, "800")])
            }
            OptionRow(T("비트레이트"), enabled: mirror) {
                Choice(o.bitRate, [2, 4, 8, 12, 16, 24, 32, 48].map { ($0, $0 == 8 ? T("8 Mbps (기본)") : "\($0) Mbps") })
            }
            OptionRow(T("최대 프레임 속도"), enabled: mirror) {
                Choice(o.maxFps, [(0, T("제한 없음")), (30, "30 fps"), (60, "60 fps"), (90, "90 fps"), (120, "120 fps")])
            }
            OptionRow(T("비디오 코덱"), T("H.265와 AV1은 휴대폰이 지원해야 합니다."), enabled: mirror) {
                Choice(o.videoCodec, [("h264", T("H.264 (기본)")), ("h265", "H.265"), ("av1", "AV1")])
            }
            OptionRow(T("가상 디스플레이"), T("휴대폰 화면과 별개인 새 화면을 만들어 그 화면을 띄웁니다."), enabled: display) {
                toggle(o.newDisplay)
            }
            if m.o.newDisplay && display {
                OptionRow(T("가상 디스플레이 크기"), T("예: 1920x1080 또는 1920x1080/420 (뒤의 수는 DPI)")) {
                    Field(o.displaySize, T("휴대폰 화면과 같게"), width: 190)
                }
                OptionRow(T("창 크기에 맞춤"), T("창 크기를 바꾸면 가상 디스플레이의 해상도도 따라 바뀝니다.")) {
                    toggle(o.flex)
                }
            }
            OptionRow(T("시작할 앱"), T("패키지 이름을 적습니다. 앞에 ?를 붙이면 앱 이름으로 찾습니다."), enabled: display && m.o.control) {
                Field(o.startApp, T("예: org.mozilla.firefox"), width: 220)
            }
        case .audio:
            OptionRow(T("소리 전달"), T("휴대폰의 소리를 이 Mac에서 재생합니다. Android 11 이상에서 됩니다."), enabled: mirror) {
                toggle(o.audio)
            }
            OptionRow(T("소리 소스"), T("‘기기 출력 전체’를 고르면 미러링하는 동안 휴대폰에서는 소리가 나지 않습니다."), enabled: m.o.hasAudio) {
                Choice(o.audioSource, [("output", T("기기 출력 전체 (기본)")), ("playback", T("앱 재생음")), ("mic", T("마이크"))])
            }
            OptionRow(T("휴대폰에서도 재생"), T("소리 소스가 ‘앱 재생음’일 때만 쓸 수 있습니다."), enabled: m.o.hasAudio && m.o.audioSource == "playback") {
                toggle(o.audioDup)
            }
            Text(T("소리는 압축하지 않고 받습니다 (16비트 · 48 kHz · 스테레오)."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        case .control:
            OptionRow(T("Mac에서 조작"), T("끄면 화면을 보기만 합니다."), enabled: display) {
                toggle(o.control)
            }
            OptionRow(T("키보드"), T("SDK는 누른 키를 Android에 알려 줍니다. UHID는 휴대폰에 실제 키보드를 꽂은 것처럼 동작해 한글 입력도 휴대폰의 방식 그대로 됩니다."), enabled: controls) {
                Choice(o.keyboard, m.o.inputOnly
                       ? [("", T("UHID (기본)")), ("sdk", "SDK"), ("disabled", T("사용 안 함"))]
                       : [("", T("SDK (기본)")), ("uhid", "UHID"), ("disabled", T("사용 안 함"))])
            }
            OptionRow(T("마우스"), T("SDK는 클릭한 자리를 그대로 터치합니다. UHID는 휴대폰에 실제 마우스를 꽂은 것처럼 포인터가 나타나며, 창을 클릭하면 포인터가 잡히고 ⌃⌥를 함께 눌렀다 떼면 풀립니다."), enabled: controls) {
                Choice(o.mouse, m.o.inputOnly
                       ? [("", T("UHID (기본)")), ("disabled", T("사용 안 함"))]
                       : [("", T("SDK (기본)")), ("uhid", "UHID"), ("disabled", T("사용 안 함"))])
            }
            OptionRow(T("클립보드 자동 동기화"), T("복사한 내용을 Mac과 휴대폰이 서로 주고받습니다."), enabled: controls) {
                toggle(o.clipboard)
            }
        case .device:
            OptionRow(T("무선 연결"), T("USB로 연결된 기기를 Wi‑Fi 연결로 바꿔 미러링합니다. 같은 네트워크에 있어야 합니다.")) {
                toggle(o.wireless)
            }
            if m.o.wireless {
                OptionRow(T("기기 주소"), T("이미 무선 디버깅이 켜진 기기라면 주소를 적습니다. 비워 두면 USB로 연결된 기기에서 찾습니다.")) {
                    Field(o.address, T("예: 192.168.0.10:5555"), width: 200)
                }
            }
            OptionRow(T("휴대폰 화면 끄기"), T("미러링하는 동안 휴대폰 화면을 꺼 둡니다."), enabled: controls) {
                toggle(o.screenOff)
            }
            OptionRow(T("깨어 있는 상태 유지"), T("충전 중일 때 휴대폰이 잠들지 않게 합니다."), enabled: controls) {
                toggle(o.stayAwake)
            }
            OptionRow(T("시작할 때 화면 켜지 않기"), enabled: !m.o.camera || m.o.inputOnly) {
                toggle(o.noPowerOn)
            }
            OptionRow(T("종료할 때 화면 끄기"), enabled: controls) {
                toggle(o.powerOffOnClose)
            }
            OptionRow(T("터치 위치 표시"), T("휴대폰을 직접 터치한 자리를 화면에 표시합니다."), enabled: controls) {
                toggle(o.showTouches)
            }
        case .window:
            OptionRow(T("항상 위에 표시"), enabled: mirror) {
                toggle(o.alwaysOnTop)
            }
            OptionRow(T("전체 화면으로 시작"), enabled: mirror) {
                toggle(o.fullscreen)
            }
            OptionRow(T("전체 화면 방식"), m.o.fullscreenStyle == "macos" ? T("macOS 전체 화면: 다른 앱처럼 별도의 화면(Space)으로 전환됩니다.")
                                                                      : T("테두리 없는 창: 창이 노치 주변까지 화면 전체를 덮습니다.")) {
                Choice(o.fullscreenStyle, [("cover", T("테두리 없는 창 (권장)")), ("macos", T("macOS 전체 화면"))])
            }
            OptionRow(T("화면 보호기 막기"), T("미러링하는 동안 이 Mac의 화면이 꺼지거나 화면 보호기가 켜지지 않게 합니다.")) {
                toggle(o.noScreensaver)
            }
        case .record:
            OptionRow(T("녹화"), T("미러링하는 동안 화면과 소리를 파일로 저장합니다. 화면을 돌리면 녹화는 거기서 끝납니다."), enabled: mirror) {
                toggle(o.record)
            }
            OptionRow(T("파일 형식"), enabled: m.o.record && mirror) {
                Choice(o.recordFormat, [("mp4", "MP4"), ("mov", "MOV")])
            }
            OptionRow(T("저장 위치"), T("동영상 폴더의 Soras 폴더에 scrcpy-날짜-시각 이름으로 저장합니다.")) {
                SoftButton {
                    try? FileManager.default.createDirectory(at: ScrcpyOptions.recordFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ScrcpyOptions.recordFolder)
                } label: {
                    Text(T("폴더 열기")).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 24)
                }
            }
            if let file = m.lastRecording {
                OptionRow(T("마지막 녹화"), file.lastPathComponent) {
                    SoftButton { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: {
                        Text(T("Finder에서 보기")).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 24)
                    }
                }
            }
        case .more:
            OptionRow(T("서버 추가 옵션"), T("여기에 없는 옵션을 휴대폰의 scrcpy 서버에 key=value 꼴로 그대로 전합니다.")) {
                Field(o.extra, T("예: crop=1080:1920:0:0"), width: 240)
            }
            OptionRow(T("모든 옵션 초기화"), T("이 화면의 옵션을 scrcpy 기본값으로 되돌립니다.")) {
                SoftButton { m.o = ScrcpyOptions() } label: {
                    Text(T("초기화")).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 24)
                }
                .disabled(m.o == ScrcpyOptions())
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(T("연결 기록")).font(.system(size: 12.5, weight: .medium))
                Text(m.log.isEmpty ? T("아직 실행한 적이 없습니다.") : m.log.suffix(60).joined(separator: "\n"))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.paper.opacity(0.22)))
            }
            .padding(.vertical, 10)
        case .keys:
            Text(T("미러링 화면에서 쓰는 단축키입니다. 오른쪽 클릭은 뒤로, 휠 클릭은 홈입니다."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 9)
            ForEach(Self.shortcuts, id: \.0) { keys, what in
                HStack {
                    Text(what)
                    Spacer(minLength: 12)
                    Text(keys).font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.ink.opacity(0.1)))
                }
                .frame(height: 32)
                .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(0.07)).frame(height: 1) }
            }
        }
    }

    private static var shortcuts: [(String, String)] { [
        ("⌘H", T("홈")),
        ("⌘B", T("뒤로")),
        ("⌘S", T("최근 앱")),
        ("⌘↑ / ⌘↓", T("볼륨 올리기 / 내리기")),
        ("⌘P", T("전원 버튼")),
        ("⌘O", T("휴대폰 화면 끄기 (미러링은 계속)")),
        ("⇧⌘O", T("휴대폰 화면 켜기")),
        ("⌘R", T("화면 회전")),
        ("⌘N / ⇧⌘N", T("알림 패널 열기 / 닫기")),
        ("⌘F", T("전체 화면")),
        ("⌘C / ⌘X / ⌘V", T("복사 / 오려두기 / 붙여넣기")),
        ("⌃⌥", T("잡힌 키보드와 마우스 풀기 (UHID · 입력 전용)")),
        ("⇧⌘H", T("홈 화면으로")),
        (T("파일 끌어다 놓기"), T("APK는 설치, 다른 파일은 Download 폴더로 복사")),
    ] }
}

/// One category of options, in the row above them
private struct TabChip: View {
    var title: String
    var symbol: String
    var selected: Bool
    var compact = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 4 : 5) {
                Image(systemName: symbol).font(.system(size: compact ? 10.5 : 11, weight: .medium))
                Text(title).font(.system(size: compact ? 11.5 : 12.5, weight: selected ? .semibold : .regular)).fixedSize()
            }
            .foregroundStyle(selected ? Color.ink : Color.ink.opacity(0.78))
            .padding(.horizontal, compact ? 7 : 10).frame(height: 30)
            .background(Capsule().fill(Color.ink.opacity(selected ? 0.2 : hover ? 0.1 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .accessibilityLabel(title)
    }
}

/// One option: its name (and a line about it) on the left, its switch, list or field on the right
private struct OptionRow<Control: View>: View {
    var title: String
    var hint: String
    var enabled: Bool
    @ViewBuilder var control: () -> Control
    @Environment(\.narrowOptions) private var narrow
    init(_ title: String, _ hint: String = "", enabled: Bool = true, @ViewBuilder control: @escaping () -> Control) {
        self.title = title; self.hint = hint; self.enabled = enabled; self.control = control
    }
    var body: some View {
        Group {
            if narrow {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(title).font(.system(size: 12.5, weight: .medium))
                        Spacer(minLength: 6)
                        control().accessibilityLabel(title)
                    }
                    if !hint.isEmpty {
                        Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 12.5, weight: .medium))
                        if !hint.isEmpty {
                            Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    control().accessibilityLabel(title)
                }
            }
        }
        .padding(.vertical, 9)
        .frame(minHeight: 44)
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ink.opacity(0.07)).frame(height: 1) }
    }
}

/// A list of values to pick one from
private struct Choice<Value: Hashable>: View {
    @Binding var value: Value
    var choices: [(Value, String)]
    init(_ value: Binding<Value>, _ choices: [(Value, String)]) { _value = value; self.choices = choices }
    var body: some View {
        Picker("", selection: $value) {
            ForEach(choices, id: \.0) { c in Text(c.1).tag(c.0) }
        }
        .pickerStyle(.menu).labelsHidden().fixedSize()
    }
}

/// A short text to type in
private struct Field: View {
    @Binding var text: String
    var placeholder: String
    var width: CGFloat
    @Environment(\.narrowOptions) private var narrow
    init(_ text: Binding<String>, _ placeholder: String, width: CGFloat) {
        _text = text; self.placeholder = placeholder; self.width = width
    }
    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .autocorrectionDisabled()
            .padding(.horizontal, 9)
            .frame(width: narrow ? min(width, 170) : width, height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.ink.opacity(0.1)))
    }
}

/// What is known about the cable and the phone's screen, as small lines
struct PhoneFactLines: View {
    @ObservedObject var m: ScrcpyModel
    var body: some View {
        let d = m.device
        VStack(alignment: .leading, spacing: 7) {
            if let d, d.ready {
                if d.wireless {
                    line("wifi", T("연결"), T("무선 (Wi‑Fi)"))
                } else {
                    line("cable.connector", T("USB 연결"), m.usb.isEmpty ? T("확인하는 중…") : m.usb)
                }
                line("smartphone", T("현재 화면"), m.screen.isEmpty ? T("확인하는 중…") : m.screen)
            }
        }
    }
    private func line(_ symbol: String, _ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The screen before the start

/// On the left the phone and the start button, on the right the options, and under them the command
/// these options make (it is a terminal program after all).
struct ScrcpyView: View {
    @ObservedObject var m: ScrcpyModel
    var back: () -> Void
    var windowAction: (WindowAction) -> Void = { _ in }
    @State private var tab = ScrcpyTab.video
    @State private var copied = false
    @State private var overBack = false

    static let size = CGSize(width: 1012, height: 640)
    private let leftWidth: CGFloat = 288

    // (made again when the language changes: this view's own texts, and everything under it)
    @ObservedObject var language = Lang.shared
    var body: some View { languageBody.followsLanguage() }

    @ViewBuilder private var languageBody: some View {
        let shown = m.cover == .none
        ZStack(alignment: .topLeading) {
            Color.selucidGrey
            GlassEffectContainer(spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 12) {
                        phoneCard
                        aboutRow
                    }
                    .frame(width: leftWidth)
                    optionsPanel
                }
            }
            .padding(.horizontal, 24).padding(.top, 54).padding(.bottom, 24)
            // the size it always has; in the middle while the window turns into something else
            .frame(width: Self.size.width, height: Self.size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.97)
            .allowsHitTesting(shown)

            HStack(spacing: 12) {
                TrafficLights(canFullscreen: false, action: windowAction)
                Button(action: back) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .bold))
                        Text(T("홈 화면")).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(Color.ink.opacity(overBack ? 0.16 : 0.05)))
                    .glassEffect(.regular, in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { overBack = $0 }
                .opacity(shown ? 1 : 0)
            }
            .padding(.leading, 14).padding(.top, 13)
            // what the window turns into: the black of a picture that has not come yet
            Color.black.opacity(m.cover == .black ? 1 : 0).allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .font(.system(size: 12.5))
        .animation(.easeInOut(duration: 0.2), value: m.phase)
        .animation(.easeInOut(duration: 0.2), value: m.problem)
        .animation(.easeInOut(duration: 0.2), value: m.devices)
        .animation(.easeInOut(duration: 0.2), value: m.usb)
        .animation(.easeInOut(duration: 0.2), value: m.screen)
        .animation(.easeOut(duration: 0.12), value: overBack)
    }

    // MARK: the phone and the button

    private var phoneCard: some View {
        let d = m.device
        let busy = m.phase != .idle
        return VStack(spacing: 0) {
            MirrorMark(play: m.cover == .none)
                .foregroundStyle(Color.ink.opacity(0.94))
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.ink.opacity(0.05)))
                .glassEffect(.regular, in: .circle)
                .padding(.bottom, 16)
            Text(headline(d)).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(subline(d)).font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if m.devices.count > 1 && !busy {
                Picker("", selection: $m.o.serial) {
                    Text(T("자동 선택")).tag("")
                    ForEach(m.devices) { dev in Text(dev.name + (dev.wireless ? T(" · 무선") : "")).tag(dev.serial) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
                .padding(.top, 12)
                .accessibilityLabel(T("기기 선택"))
            }
            if d?.ready == true {
                PhoneFactLines(m: m)
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.ink.opacity(0.06)))
                    .padding(.top, 16)
                    .transition(.opacity)
            }
            Spacer(minLength: 14)

            if !m.problem.isEmpty {
                Text(m.problem).font(.system(size: 11.5)).foregroundStyle(.orange)
                    .multilineTextAlignment(.center).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            if busy {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(m.phase == .stopping ? T("종료하는 중…") : T("연결하는 중…")).font(.system(size: 13, weight: .medium))
                    }
                    .frame(maxWidth: .infinity).frame(height: 34)
                    SoftButton { m.stop() } label: {
                        Text(T("취소")).font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 34)
                    }
                    .disabled(m.phase == .stopping)
                }
            } else {
                Button { m.start() } label: {
                    Label(m.o.inputOnly ? T("입력 전용 시작") : T("미러링 시작"), systemImage: m.o.inputOnly ? "keyboard" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 26)
                }
                .buttonStyle(.glassProminent)
                .disabled(!m.canStart)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 20)
        .frame(width: leftWidth).frame(maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }

    private func headline(_ d: AndroidDevice?) -> String {
        if let d { return d.name }
        return m.byAddress ? m.o.address.trimmingCharacters(in: .whitespaces) : T("연결된 기기 없음")
    }

    private func subline(_ d: AndroidDevice?) -> String {
        guard let d else {
            if m.byAddress { return T("입력한 주소로 무선 연결합니다.") }
            if !m.o.serial.isEmpty { return T("선택한 기기가 연결되어 있지 않습니다.") }
            return m.looked ? T("USB로 연결하고 휴대폰에서 USB 디버깅을 켜 주세요.") : T("기기를 찾는 중…")
        }
        switch d.state {
        case "device": return (d.wireless ? T("무선") : "USB") + T(" 연결됨 · ") + d.serial
        case "unauthorized": return T("휴대폰 화면에서 USB 디버깅을 허용해 주세요.")
        case "offline": return T("기기가 응답하지 않습니다. 케이블을 다시 연결해 주세요.")
        default: return d.state
        }
    }

    /// Which scrcpy this is, and where it comes from
    private var aboutRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("scrcpy " + ScrcpyModel.version).font(.system(size: 12.5, weight: .medium))
                Text("Genymobile · Apache-2.0").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            SourceLink(url: ScrcpyModel.source, name: "scrcpy")
        }
        .padding(.leading, 18).padding(.trailing, 10)
        .frame(width: leftWidth, height: 54)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    // MARK: the options

    private var optionsPanel: some View {
        VStack(spacing: 0) {
            ScrcpyOptionsPanel(m: m, tab: $tab)
            Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
            commandBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }

    /// The command these options make
    private var commandBar: some View {
        HStack(spacing: 10) {
            ScrcpyPresetButton(m: m)
            Image(systemName: "terminal").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(m.o.commandLine())
                .font(.system(size: 11.5, design: .monospaced)).lineLimit(2).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(T("터미널의 scrcpy로 같은 설정을 쓸 때의 명령"))
            SoftButton {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(m.o.commandLine(), forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium))
                    .frame(width: 28, height: 24)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(T("명령 복사"))
            .accessibilityLabel(T("명령 복사"))
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }
}
