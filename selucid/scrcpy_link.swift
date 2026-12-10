// Selucid: the link to scrcpy's server on the phone.
//
// scrcpy is two programs: a small server that adb starts on the phone (scrcpy-server, unchanged, as
// Genymobile released it) and a client on the computer that shows what the server sends. The released
// client draws in a window of its own. So that the picture can be a part of Selucid's window, with
// Selucid's glass over it, the client's side is done here instead: the same steps, the same messages
// (read from scrcpy 5.0.1's source: app/src/server.c, demuxer.c, control_msg.c and the server's
// DesktopConnection / Streamer / ControlMessageReader).
//
//   adb push  scrcpy-server -> /data/local/tmp/scrcpy-server.jar
//   adb forward tcp:<port> localabstract:scrcpy_<id>
//   adb shell CLASSPATH=… app_process / com.genymobile.scrcpy.Server 5.0.1 scid=<id> tunnel_forward=true …
//   then up to three connections to <port>, in this order: video, audio, control.
//
// Video comes as H.264 / H.265 (Annex B) or AV1 and goes to an AVSampleBufferDisplayLayer; sound is
// asked for uncompressed (16-bit, 48 kHz, stereo), so nothing has to be decoded for it.

import AppKit
import AVFoundation
import CoreMedia
import IOKit

// MARK: - adb

enum Adb {
    static var path: String? { ADB_CANDIDATES.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// Runs adb to its end and gives what it said. Not for the main thread: a phone can take its time.
    @discardableResult
    static func run(_ args: [String], timeout: TimeInterval = 20) -> (ok: Bool, out: String) {
        guard let adb = path else { return (false, T("adb를 찾지 못했습니다.")) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: adb)
        p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, T("adb를 실행하지 못했습니다.")) }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - What the cable and the phone's screen are

enum PhoneFacts {
    /// The USB link of the phone with this serial number, as the Mac negotiated it:
    /// "USB 2.0 · 480 Mbps". It is the slowest of the three (port, cable, phone) that decides it,
    /// so with a fast port and a fast phone it tells what the cable is. nil: not on USB.
    static func usbLink(serial: String) -> String? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(dev, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard (prop("USB Serial Number") as? String ?? prop("kUSBSerialNumberString") as? String) == serial else { continue }
            var bps = (prop("UsbLinkSpeed") as? NSNumber)?.doubleValue ?? 0
            if bps <= 0, let s = (prop("Device Speed") as? NSNumber)?.intValue {
                bps = [1.5e6, 12e6, 480e6, 5e9, 10e9, 20e9].indices.contains(s) ? [1.5e6, 12e6, 480e6, 5e9, 10e9, 20e9][s] : 0
            }
            return describe(bps: bps)
        }
        return nil
    }

    /// An Android phone on the cable, whatever adb says: its name and link speed, and whether it offers
    /// USB debugging at all (no "ADB Interface": debugging, or developer options, are off on the phone)
    struct UsbAndroid: Equatable { var name: String; var speed: String; var debugging: Bool }

    static func usbAndroid() -> UsbAndroid? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            func prop(_ e: io_registry_entry_t, _ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(e, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let product = prop(dev, "USB Product Name") as? String ?? prop(dev, "kUSBProductString") as? String ?? ""
            // what its interfaces are: MTP (Android's file transfer), ADB
            var mtp = false, adb = false
            var kids: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(dev, kIOServicePlane, &kids) == KERN_SUCCESS {
                while case let k = IOIteratorNext(kids), k != 0 {
                    defer { IOObjectRelease(k) }
                    let name = (prop(k, "kUSBString") as? String ?? "").uppercased()
                    let cls = (prop(k, "bInterfaceClass") as? NSNumber)?.intValue ?? -1   // (255/0x42/1: ADB)
                    let sub = (prop(k, "bInterfaceSubClass") as? NSNumber)?.intValue ?? -1
                    let proto = (prop(k, "bInterfaceProtocol") as? NSNumber)?.intValue ?? -1
                    if name == "MTP" { mtp = true }   // (Android's file transfer; a camera's is "PTP")
                    if name.contains("ADB") || (cls == 255 && sub == 0x42 && proto == 1) { adb = true }
                }
                IOObjectRelease(kids)
            }
            guard product.localizedCaseInsensitiveContains("android") || mtp || adb else { continue }
            var bps = (prop(dev, "UsbLinkSpeed") as? NSNumber)?.doubleValue ?? 0
            if bps <= 0, let s = (prop(dev, "Device Speed") as? NSNumber)?.intValue {
                bps = [1.5e6, 12e6, 480e6, 5e9, 10e9, 20e9].indices.contains(s) ? [1.5e6, 12e6, 480e6, 5e9, 10e9, 20e9][s] : 0
            }
            let vendor = prop(dev, "USB Vendor Name") as? String ?? ""
            let name = product.localizedCaseInsensitiveContains("android")
                ? (vendor.isEmpty ? T("Android 휴대폰") : String(format: T("%@ 휴대폰"), vendor.capitalized))
                : product.replacingOccurrences(of: "_", with: " ")
            return UsbAndroid(name: name, speed: describe(bps: bps), debugging: adb)
        }
        return nil
    }

    static func describe(bps: Double) -> String {
        switch bps {
        case ..<1: return "USB"
        case ..<2e6: return "USB 1.1 (Low Speed) · 1.5 Mbps"
        case ..<100e6: return "USB 1.1 (Full Speed) · 12 Mbps"
        case ..<1e9: return "USB 2.0 (High Speed) · 480 Mbps"
        case ..<7e9: return "USB 3.2 Gen 1 · 5 Gbps"
        case ..<15e9: return "USB 3.2 Gen 2 · 10 Gbps"
        case ..<30e9: return "USB 3.2 Gen 2x2 · 20 Gbps"
        default: return "USB4 · \(Int(bps / 1e9)) Gbps"
        }
    }

    /// The screen that is on right now, as Android reports it: "2520×1080 · 120 Hz · 450 dpi".
    /// (On a folding phone that is the outer or the inner screen, whichever is in use, turned as it is held.)
    static func screen(serial: String) -> String? {
        let r = Adb.run(["-s", serial, "shell",
                         "dumpsys display | grep -m1 'mOverrideDisplayInfo=DisplayInfo{.*displayId 0,'; wm density"], timeout: 6)
        guard r.ok else { return nil }
        func first(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: r.out, range: NSRange(r.out.startIndex..., in: r.out)) else { return nil }
            return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: r.out).map { String(r.out[$0]) } }
        }
        guard let size = first(#"real (\d+) x (\d+)"#), size.count == 2 else { return nil }
        var parts = ["\(size[0])×\(size[1])"]
        if let hz = first(#"renderFrameRate ([\d.]+)"#)?.first.flatMap(Double.init) { parts.append("\(Int(hz.rounded())) Hz") }
        if let dpi = (first(#"Override density: (\d+)"#) ?? first(#"Physical density: (\d+)"#))?.first { parts.append("\(dpi) dpi") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Sound

/// Plays 16-bit stereo PCM as it comes, through a small ring buffer (the same way the Android side's
/// sound is played, main.swift).
final class PCMPlayer {
    private var engine: AVAudioEngine?
    private let rate = 48000
    private var ring = [Float](repeating: 0, count: 48000 * 2)   // 1 s of stereo
    private var readIdx = 0, count = 0, started = false
    private var lock = os_unfair_lock()
    var volume: Float = 1 { didSet { apply() } }
    var muted = false { didSet { apply() } }
    private func apply() { engine?.mainMixerNode.outputVolume = muted ? 0 : volume }

    // in stereo frames
    private var startFrames: Int { rate * 40 / 1000 }
    private var maxFrames: Int { rate * 140 / 1000 }
    private var trimToFrames: Int { rate * 50 / 1000 }

    func start() {
        guard engine == nil else { return }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
        let src = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frameCount, abl in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let L = bufs[0].mData!.assumingMemoryBound(to: Float.self)
            let R = bufs[1].mData!.assumingMemoryBound(to: Float.self)
            os_unfair_lock_lock(&self.lock)
            if !self.started && self.count >= self.startFrames { self.started = true }
            let cap = self.ring.count / 2
            for i in 0..<Int(frameCount) {
                if self.started && self.count > 0 {
                    L[i] = self.ring[self.readIdx * 2]; R[i] = self.ring[self.readIdx * 2 + 1]
                    self.readIdx = (self.readIdx + 1) % cap; self.count -= 1
                } else {
                    L[i] = 0; R[i] = 0
                    if self.started { self.started = false }   // ran dry: fill up a little again first
                }
            }
            os_unfair_lock_unlock(&self.lock)
            return noErr
        }
        let e = AVAudioEngine()
        e.attach(src)
        e.connect(src, to: e.mainMixerNode, format: fmt)
        do { try e.start() } catch { NSLog("Selucid: scrcpy sound engine failed: \(error)") }
        engine = e
        apply()
    }

    func stop() {
        engine?.stop(); engine = nil
        os_unfair_lock_lock(&lock); count = 0; readIdx = 0; started = false; os_unfair_lock_unlock(&lock)
    }

    /// s16le, two channels
    func push(_ pcm: [UInt8]) {
        let frames = pcm.count / 4
        os_unfair_lock_lock(&lock)
        let cap = ring.count / 2
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for f in 0..<frames {
                let w = (readIdx + count) % cap
                ring[w * 2] = Float(Int16(littleEndian: s[f * 2])) / 32768
                ring[w * 2 + 1] = Float(Int16(littleEndian: s[f * 2 + 1])) / 32768
                if count < cap { count += 1 } else { readIdx = (readIdx + 1) % cap }
            }
        }
        if count > maxFrames {   // too far behind: skip ahead
            let drop = count - trimToFrames
            readIdx = (readIdx + drop) % cap; count -= drop
        }
        os_unfair_lock_unlock(&lock)
    }
}

// MARK: - Recording

/// Writes what arrives into a movie file: the video as it is (not encoded again), the sound as AAC.
final class MirrorRecorder {
    let url: URL
    private let writer: AVAssetWriter
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var videoFormat: CMFormatDescription?
    private var began = false, over = false
    private var beganAt = CMTime.zero
    private let wantsAudio: Bool
    private let lock = NSLock()
    private lazy var pcmFormat: CMAudioFormatDescription? = {
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
                                            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var f: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        return f
    }()

    init?(url: URL, mov: Bool, audio: Bool) {
        try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: mov ? .mov : .mp4) else { return nil }
        self.url = url; writer = w; wantsAudio = audio
    }

    /// false: this picture cannot go into the file that was begun (the phone was turned: another size)
    func video(_ sb: CMSampleBuffer, key: Bool, format: CMFormatDescription) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !over else { return true }
        if !began {
            guard key else { return true }   // a movie begins with a whole picture
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
            v.expectsMediaDataInRealTime = true
            guard writer.canAdd(v) else { over = true; return false }
            writer.add(v); videoIn = v; videoFormat = format
            if wantsAudio {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000,
                ])
                a.expectsMediaDataInRealTime = true
                if writer.canAdd(a) { writer.add(a); audioIn = a }
            }
            guard writer.startWriting() else { over = true; return false }
            beganAt = CMSampleBufferGetPresentationTimeStamp(sb)
            writer.startSession(atSourceTime: beganAt)
            began = true
        }
        guard let v = videoIn, let f = videoFormat, CMFormatDescriptionEqual(f, otherFormatDescription: format) else { return false }
        if v.isReadyForMoreMediaData { v.append(sb) }
        return writer.status == .writing
    }

    func audio(_ pcm: [UInt8], ptsMicros: Int64) {
        lock.lock(); defer { lock.unlock() }
        guard began, !over, let a = audioIn, a.isReadyForMoreMediaData, let fmt = pcmFormat else { return }
        let pts = CMTime(value: ptsMicros, timescale: 1_000_000)
        guard pts >= beganAt, pcm.count >= 4 else { return }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: pcm.count, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: pcm.count,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let bb = block else { return }
        pcm.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: pcm.count) }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb, formatDescription: fmt,
                                                                   sampleCount: pcm.count / 4, presentationTimeStamp: pts,
                                                                   packetDescriptions: nil, sampleBufferOut: &sample) == noErr,
              let sb = sample else { return }
        a.append(sb)
    }

    /// done(true): there is a movie in the file
    func finish(_ done: @escaping (Bool) -> Void) {
        lock.lock()
        guard !over else { lock.unlock(); return }
        over = true
        let had = began
        lock.unlock()
        guard had, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            done(false); return
        }
        videoIn?.markAsFinished(); audioIn?.markAsFinished()
        writer.finishWriting { [writer] in done(writer.status == .completed) }
    }
}

// MARK: - The link

final class ScrcpyLink {
    struct Plan {
        var serial = ""
        /// "key=value" for the server, after the ones that are always given
        var serverArgs: [String] = []
        var video = true, audio = true, control = true
        /// Connect to this address first (a phone whose wireless debugging is already on)
        var address: String?
        /// Turn the USB phone's adb to Wi-Fi first, and use that
        var toWireless = false
        var recordTo: URL?
    }

    static let version = "5.0.1"
    private static let devicePath = "/data/local/tmp/scrcpy-server.jar"

    let plan: Plan
    let layer: AVSampleBufferDisplayLayer
    let player = PCMPlayer()
    /// The phone this link is to (an address, once it went wireless)
    private(set) var serial: String

    // all of these are called on the main thread
    var onLog: (String) -> Void = { _ in }
    /// The connections are up. What the phone calls itself.
    var onUp: (String) -> Void = { _ in }
    /// The size of the picture (at the start, and whenever the phone is turned). true: it follows our own request.
    var onSize: (Int, Int, Bool) -> Void = { _, _, _ in }
    /// It is over. "" = as asked.
    var onEnd: (String) -> Void = { _ in }
    var onClipboard: (String) -> Void = { _ in }
    /// Something worth telling that is not the end of it
    var onNote: (String) -> Void = { _ in }
    var onRecorded: (URL?) -> Void = { _ in }

    // counted by the video thread, read (and set back to 0) about once a second
    var frames = 0, bytes = 0
    private(set) var codecName = ""

    private var server: Process?
    private var port: UInt16 = 0
    private var fds: [Int32] = []
    private var controlFd: Int32 = -1
    private let state = NSLock()
    private var stopping = false, ended = false
    private let controlQueue = DispatchQueue(label: "selucid.scrcpy.control")
    private var errors: [String] = []
    private var pendingLine = Data()

    private var format: CMVideoFormatDescription?
    private var paramSets: [[UInt8]] = []
    private var needKey = true
    private var size = (0, 0)
    private var av1: Receiver?
    private var recorder: MirrorRecorder?

    init(plan: Plan, layer: AVSampleBufferDisplayLayer) {
        self.plan = plan; self.layer = layer; serial = plan.serial
    }

    func start() {
        Thread.detachNewThread { [self] in run() }
    }

    /// Ends it. onEnd("") follows.
    func stop() {
        state.lock()
        stopping = true
        let open = fds
        state.unlock()
        for fd in open { shutdown(fd, SHUT_RDWR) }
    }

    /// The app is going: no time for anything but letting go
    func stopNow() {
        stop()
        server?.terminate()
        if port != 0, let adb = Adb.path {
            let p = Process(); p.executableURL = URL(fileURLWithPath: adb)
            p.arguments = ["-s", serial, "forward", "--remove", "tcp:\(port)"]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }

    private var isStopping: Bool { state.lock(); defer { state.unlock() }; return stopping }

    private func say(_ line: String) {
        guard !line.isEmpty else { return }
        DispatchQueue.main.async { self.onLog(line) }
    }

    // MARK: starting

    private func run() {
        guard Adb.path != nil else { return finish(T("adb를 찾지 못했습니다.")) }
        guard let jar = Bundle.main.path(forResource: "scrcpy-server", ofType: nil) else {
            return finish(T("앱 안에서 scrcpy 서버를 찾지 못했습니다."))
        }
        if let why = goWireless() { return finish(why) }
        if isStopping { return finish("") }

        say("$ adb -s \(serial) push scrcpy-server \(Self.devicePath)")
        let push = Adb.run(["-s", serial, "push", jar, Self.devicePath])
        guard push.ok else { return finish(T("scrcpy 서버를 기기로 보내지 못했습니다.\n") + lastLine(push.out)) }

        // forwards left by a run that could not end properly (the app was killed): only one mirror runs at a time
        for line in Adb.run(["forward", "--list"], timeout: 5).out.split(separator: "\n") where line.contains("localabstract:scrcpy_") {
            let w = line.split(separator: " ")
            if w.count >= 2 { Adb.run(["-s", String(w[0]), "forward", "--remove", String(w[1])], timeout: 5) }
        }
        let scid = UInt32.random(in: 1...0x7FFF_FFFF)
        let name = String(format: "scrcpy_%08x", scid)
        port = Self.freePort()
        let fwd = Adb.run(["-s", serial, "forward", "tcp:\(port)", "localabstract:\(name)"])
        guard fwd.ok else { return finish(T("기기로 가는 통로를 열지 못했습니다.\n") + lastLine(fwd.out)) }

        var args = [String(format: "scid=%08x", scid), "log_level=info", "tunnel_forward=true"]
        if !plan.video { args.append("video=false") }
        if !plan.audio { args.append("audio=false") }
        if !plan.control { args.append("control=false") }
        args += plan.serverArgs
        say("$ adb shell app_process / com.genymobile.scrcpy.Server \(Self.version) " + args.joined(separator: " "))

        let p = Process(); p.executableURL = URL(fileURLWithPath: Adb.path!)
        p.arguments = ["-s", serial, "shell", "CLASSPATH=" + Self.devicePath, "app_process", "/",
                       "com.genymobile.scrcpy.Server", Self.version] + args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            self?.takeServerOutput(d)
        }
        do { try p.run() } catch { return finish(T("scrcpy 서버를 시작하지 못했습니다.")) }
        server = p

        // The first connection only counts once the server has answered on it with one byte:
        // adb takes a connection to the port even while nothing listens behind it yet.
        var first: Int32 = -1
        for _ in 0..<150 {
            if isStopping { return finish("") }
            if !p.isRunning { return finish(serverProblem(T("scrcpy 서버가 시작되지 않았습니다."))) }
            let fd = Self.connect(port)
            if fd >= 0 {
                var tv = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var b: UInt8 = 0
                if recv(fd, &b, 1, 0) == 1 { first = fd; break }
                close(fd)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard first >= 0 else { return finish(serverProblem(T("기기의 scrcpy 서버에 연결하지 못했습니다."))) }
        var none = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(first, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))

        var socks = [first]
        let wanted = [plan.video, plan.audio, plan.control].filter { $0 }.count
        while socks.count < wanted {
            let fd = Self.connect(port)
            guard fd >= 0 else {
                socks.forEach { close($0) }
                return finish(serverProblem(T("기기의 scrcpy 서버에 연결하지 못했습니다.")))
            }
            socks.append(fd)
        }
        state.lock(); fds = socks; let stopped = stopping; state.unlock()
        if stopped { for fd in socks { shutdown(fd, SHUT_RDWR) } }

        guard let nameBytes = readFully(first, 64) else { return finish(serverProblem(T("기기와의 연결이 끊어졌습니다."))) }
        let device = String(decoding: nameBytes.prefix { $0 != 0 }, as: UTF8.self)

        var next = 0
        let videoFd = plan.video ? socks[next] : -1; if plan.video { next += 1 }
        let audioFd = plan.audio ? socks[next] : -1; if plan.audio { next += 1 }
        controlFd = plan.control ? socks[next] : -1

        if let file = plan.recordTo, plan.video {
            recorder = MirrorRecorder(url: file, mov: file.pathExtension.lowercased() == "mov", audio: plan.audio)
        }
        if plan.audio { DispatchQueue.main.sync { player.start() } }
        DispatchQueue.main.async { self.onUp(device) }

        if audioFd >= 0 { Thread.detachNewThread { [self] in audioLoop(audioFd) } }
        if controlFd >= 0 { let fd = controlFd; Thread.detachNewThread { [self] in controlLoop(fd) } }
        if videoFd >= 0 { videoLoop(videoFd) }
    }

    /// The wireless ways of reaching the phone (scrcpy's --tcpip). nil = fine.
    private func goWireless() -> String? {
        func connect(_ addr: String) -> Bool {
            say("$ adb connect \(addr)")
            for _ in 0..<4 {
                let r = Adb.run(["connect", addr], timeout: 8)
                say(r.out)
                if r.out.contains("connected to") { return true }
                Thread.sleep(forTimeInterval: 0.6)
            }
            return false
        }
        if let a = plan.address {
            let addr = a.contains(":") ? a : a + ":5555"
            guard connect(addr) else { return T("%@에 무선으로 연결하지 못했습니다.", "\(addr)") }
            serial = addr
        } else if plan.toWireless, !serial.contains(":") {
            let route = Adb.run(["-s", serial, "shell", "ip", "route"], timeout: 8).out
            // "192.168.0.0/24 dev wlan0 proto kernel scope link src 192.168.0.23"
            var ip = ""
            for line in route.split(separator: "\n") where line.contains("wlan") {
                let w = line.split(separator: " ")
                if let i = w.firstIndex(of: "src"), i + 1 < w.count { ip = String(w[i + 1]); break }
            }
            guard !ip.isEmpty else { return T("기기의 Wi‑Fi 주소를 찾지 못했습니다. 휴대폰이 Wi‑Fi에 연결되어 있는지 확인해 주세요.") }
            say("$ adb -s \(serial) tcpip 5555")
            say(Adb.run(["-s", serial, "tcpip", "5555"], timeout: 10).out)
            Thread.sleep(forTimeInterval: 1.5)
            guard connect(ip + ":5555") else { return T("%@:5555에 무선으로 연결하지 못했습니다. 같은 네트워크인지 확인해 주세요.", "\(ip)") }
            serial = ip + ":5555"
        }
        return nil
    }

    private func takeServerOutput(_ d: Data) {
        state.lock()
        pendingLine.append(d)
        var lines: [String] = []
        while let nl = pendingLine.firstIndex(of: 0x0A) {
            let line = String(decoding: pendingLine[pendingLine.startIndex..<nl], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            pendingLine.removeSubrange(pendingLine.startIndex...nl)
            if line.isEmpty { continue }
            lines.append(line)
            if line.contains("ERROR:") || line.hasPrefix("Aborted") || line.contains("Exception") { errors.append(line) }
        }
        state.unlock()
        lines.forEach(say)
    }

    private func lastLine(_ text: String) -> String {
        text.split(separator: "\n").last.map(String.init) ?? ""
    }

    /// What went wrong, with what the server said about it
    private func serverProblem(_ what: String) -> String {
        Thread.sleep(forTimeInterval: 0.25)   // its last words may still be on their way
        state.lock(); let e = errors.suffix(2); state.unlock()
        let said = e.map { $0.replacingOccurrences(of: "[server] ERROR: ", with: "").replacingOccurrences(of: "ERROR: ", with: "") }
        return said.isEmpty ? what : what + "\n" + said.joined(separator: "\n")
    }

    private func lost() -> String {
        if isStopping { return "" }
        // is the phone itself still there?
        let alive = Adb.run(["-s", serial, "get-state"], timeout: 4).out.contains("device")
        return serverProblem(alive ? T("미러링이 종료되었습니다.") : T("기기와의 연결이 끊어졌습니다."))
    }

    private func finish(_ why: String) {
        state.lock()
        if ended { state.unlock(); return }
        ended = true
        let open = fds; fds = []
        let asked = stopping
        state.unlock()
        for fd in open { shutdown(fd, SHUT_RDWR); close(fd) }
        controlFd = -1
        let rec = recorder; recorder = nil
        rec?.finish { ok in DispatchQueue.main.async { self.onRecorded(ok ? rec?.url : nil) } }
        DispatchQueue.main.async {
            self.player.stop()
            self.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            self.onEnd(asked ? "" : why)
        }
        // with its connections gone the server ends by itself and puts the phone back as it was
        let p = server, port = port, serial = serial
        DispatchQueue.global(qos: .utility).async {
            for _ in 0..<20 where p?.isRunning == true { Thread.sleep(forTimeInterval: 0.1) }
            if p?.isRunning == true { p?.terminate() }
            if port != 0 { Adb.run(["-s", serial, "forward", "--remove", "tcp:\(port)"], timeout: 5) }
        }
    }

    // MARK: sockets

    private static func freePort() -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET); addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { a in
            a.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0
            }
        }
        return ok ? UInt16(bigEndian: addr.sin_port) : 27183
    }

    private static func connect(_ port: UInt16) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var one: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET); addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 { close(fd); return -1 }
        return fd
    }

    private func readFully(_ fd: Int32, _ n: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: n); var got = 0
        while got < n {
            let r = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, n - got, 0) }
            if r <= 0 { return nil }
            got += r
        }
        return buf
    }

    @inline(__always) private func u32(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
    }
    @inline(__always) private func u64(_ b: [UInt8], _ at: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(b[at + $1]) }
    }

    // MARK: video

    private enum VideoCodec { case h264, h265, av1 }

    private func videoLoop(_ fd: Int32) {
        guard let id = readFully(fd, 4) else { return finish(lost()) }
        let codec: VideoCodec
        switch u32(id, 0) {
        case 0x6832_3634: codec = .h264; codecName = "H.264"
        case 0x6832_3635: codec = .h265; codecName = "H.265"
        case 0x0061_7631: codec = .av1; codecName = "AV1"
        case 0: return finish(serverProblem(T("기기가 영상을 보내지 않습니다.")))
        default: return finish(serverProblem(T("기기에서 영상 인코딩을 시작하지 못했습니다.")))
        }
        if codec == .av1 {
            let r = Receiver(layer: layer)
            r.onSize = { [weak self] w, h in self?.report(w, h, false) }   // (already on the main thread)
            av1 = r
        }
        while true {
            guard let h = readFully(fd, 12) else { break }
            if h[0] & 0x80 != 0 {   // not a picture: the size of the pictures that follow
                let w = u32(h, 4), hh = u32(h, 8)
                if w > 0, hh > 0 { size = (w, hh); let own = h[3] & 1 == 1; DispatchQueue.main.async { self.report(w, hh, own) } }
                continue
            }
            let n = u32(h, 8)
            guard n > 0, n < 64 << 20, let data = readFully(fd, n) else { break }
            let config = h[0] & 0x40 != 0, key = h[0] & 0x20 != 0
            let pts = Int64(u64(h, 0) & ((1 << 61) - 1))
            if !config { frames += 1 }
            bytes += n
            switch codec {
            case .h264: take(data, hevc: false, config: config, key: key, pts: pts)
            case .h265: take(data, hevc: true, config: config, key: key, pts: pts)
            case .av1:
                // the configuration may come wrapped ("av1C": four bytes, then the sequence header)
                let obus = config && data.first == 0x81 && data.count > 4 ? Array(data[4...]) : data
                if config { _ = splitOBUs(obus).first { $0.type == 1 }.map { av1?.makeFormat(Array($0.payload), seqObu: Array($0.whole)) } }
                else if av1?.handle(obus) == false { resetVideo() }
            }
        }
        finish(lost())
    }

    private var reported = (0, 0)
    private func report(_ w: Int, _ h: Int, _ own: Bool) {
        guard reported != (w, h) else { return }
        reported = (w, h)
        onSize(w, h, own)
    }

    /// Asks the phone for a whole picture again (after the decoder gave up)
    private func resetVideo() {
        needKey = true
        DispatchQueue.main.sync { self.layer.sampleBufferRenderer.flush(removingDisplayedImage: false, completionHandler: nil) }
        send([17])
    }

    /// Where the NAL units are in an Annex B buffer (without their start codes)
    private static func units(_ d: [UInt8]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        let n = d.count
        d.withUnsafeBufferPointer { p in
            var i = 0, start = -1
            while i + 2 < n {
                if p[i + 2] > 1 { i += 3; continue }   // no start code can end here or one further on
                if p[i] == 0 && p[i + 1] == 0 && p[i + 2] == 1 {
                    if start >= 0 {
                        var end = i
                        while end > start && p[end - 1] == 0 { end -= 1 }   // a unit never ends in a zero byte
                        if end > start { out.append(start..<end) }
                    }
                    start = i + 3; i += 3
                } else {
                    i += 1
                }
            }
            if start >= 0 && start < n { out.append(start..<n) }
        }
        return out
    }

    private func take(_ d: [UInt8], hevc: Bool, config: Bool, key: Bool, pts: Int64) {
        var sets: [[UInt8]] = []
        var slices: [Range<Int>] = []
        var total = 0
        for r in Self.units(d) {
            let type = hevc ? Int(d[r.lowerBound] >> 1) & 0x3F : Int(d[r.lowerBound]) & 0x1F
            if hevc ? (32...34).contains(type) : (type == 7 || type == 8) {
                sets.append(Array(d[r]))
            } else {
                slices.append(r); total += 4 + r.count
            }
        }
        if !sets.isEmpty && (sets != paramSets || format == nil) {
            paramSets = sets
            makeFormat(hevc: hevc)
        }
        guard !config, let fmt = format, total > 0 else { return }
        if needKey && !key { return }
        needKey = false

        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: total, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: total,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let bb = block else { return }
        // each unit with its length in front of it, instead of a start code
        var at = 0
        d.withUnsafeBufferPointer { p in
            for r in slices {
                var len = UInt32(r.count).bigEndian
                CMBlockBufferReplaceDataBytes(with: &len, blockBuffer: bb, offsetIntoDestination: at, dataLength: 4)
                CMBlockBufferReplaceDataBytes(with: p.baseAddress! + r.lowerBound, blockBuffer: bb, offsetIntoDestination: at + 4, dataLength: r.count)
                at += 4 + r.count
            }
        }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: pts, timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var sampleSize = total
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: bb, formatDescription: fmt, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr, let sb = sample else { return }
        if let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(atts, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !key {
                CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        if let rec = recorder, !rec.video(sb, key: key, format: fmt) {
            recorder = nil
            rec.finish { ok in DispatchQueue.main.async { self.onRecorded(ok ? rec.url : nil) } }
            DispatchQueue.main.async { self.onNote(T("화면 크기가 바뀌어 녹화를 마쳤습니다.")) }
        }
        let r = layer.sampleBufferRenderer
        if r.status == .failed {
            NSLog("Selucid: scrcpy renderer failed: \(String(describing: r.error))")
            resetVideo()
            return
        }
        r.enqueue(sb)
    }

    private func makeFormat(hevc: Bool) {
        var all: [UInt8] = []
        var offsets: [Int] = [], sizes: [Int] = []
        for s in paramSets { offsets.append(all.count); sizes.append(s.count); all += s }
        var f: CMVideoFormatDescription?
        let st: OSStatus = all.withUnsafeBufferPointer { p in
            let ptrs = offsets.map { p.baseAddress! + $0 }
            if hevc {
                return CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: ptrs.count,
                                                                           parameterSetPointers: ptrs, parameterSetSizes: sizes,
                                                                           nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &f)
            }
            return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: ptrs.count,
                                                                       parameterSetPointers: ptrs, parameterSetSizes: sizes,
                                                                       nalUnitHeaderLength: 4, formatDescriptionOut: &f)
        }
        guard st == noErr, let f else { NSLog("Selucid: scrcpy video format failed: \(st)"); return }
        format = f
        needKey = true
        // an older server would not say the size by itself: the pictures' own description does
        if size == (0, 0) {
            let dim = CMVideoFormatDescriptionGetDimensions(f)
            let w = Int(dim.width), h = Int(dim.height)
            DispatchQueue.main.async { self.report(w, h, false) }
        }
    }

    // MARK: sound

    private func audioLoop(_ fd: Int32) {
        guard let id = readFully(fd, 4) else { return finish(lost()) }
        let codec = u32(id, 0)
        if codec == 0 {
            // the phone cannot give its sound (Android 10 or older, or it said no): the rest goes on
            DispatchQueue.main.async { self.onNote(T("이 기기에서는 소리를 가져올 수 없어 소리 없이 진행합니다.")) }
        } else if codec == 1 {
            return finish(serverProblem(T("기기에서 소리 캡처를 시작하지 못했습니다.")))
        }
        while true {
            guard let h = readFully(fd, 12) else { break }
            let n = u32(h, 8)
            guard n < 16 << 20 else { break }
            guard n > 0 else { continue }
            guard let data = readFully(fd, n) else { break }
            if h[0] & 0x40 != 0 || codec != 0x0072_6177 { continue }   // only uncompressed sound is played
            player.push(data)
            recorder?.audio(data, ptsMicros: Int64(u64(h, 0) & ((1 << 61) - 1)))
        }
        finish(lost())
    }

    // MARK: control

    /// One control message, as scrcpy's server reads it (see the builders below)
    func send(_ msg: [UInt8]) {
        let fd = controlFd
        guard fd >= 0 else { return }
        controlQueue.async {
            var sent = 0
            msg.withUnsafeBytes { raw in
                while sent < msg.count {
                    let r = Darwin.send(fd, raw.baseAddress! + sent, msg.count - sent, 0)
                    if r <= 0 { break }
                    sent += r
                }
            }
        }
    }

    /// What the phone sends back: its clipboard, and answers that need nothing done
    private func controlLoop(_ fd: Int32) {
        while true {
            guard let t = readFully(fd, 1) else { break }
            switch t[0] {
            case 0:
                guard let l = readFully(fd, 4) else { return finish(lost()) }
                let n = u32(l, 0)
                guard n <= 1 << 20, let text = n == 0 ? [] : readFully(fd, n) else { return finish(lost()) }
                let s = String(decoding: text, as: UTF8.self)
                DispatchQueue.main.async { self.onClipboard(s) }
            case 1:
                guard readFully(fd, 8) != nil else { return finish(lost()) }
            case 2:
                guard let h = readFully(fd, 4) else { return finish(lost()) }
                let n = Int(h[2]) << 8 | Int(h[3])
                if n > 0, readFully(fd, n) == nil { return finish(lost()) }
            default:
                return finish(serverProblem(T("기기에서 알 수 없는 응답이 왔습니다.")))
            }
        }
        finish(lost())
    }
}

// MARK: - Control messages (app/src/control_msg.c)

enum Ctl {
    private static func b16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private static func b32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private static func b64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8((v >> (56 - 8 * UInt64($0))) & 0xFF) } }
    private static func position(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> [UInt8] {
        b32(UInt32(bitPattern: Int32(x))) + b32(UInt32(bitPattern: Int32(y))) + b16(w) + b16(h)
    }

    // Android key codes that are used by name
    static let home = 3, back = 4, volumeUp = 24, volumeDown = 25, power = 26, appSwitch = 187, menu = 82

    static func key(_ code: Int, down: Bool, repeating: Int = 0, meta: Int = 0) -> [UInt8] {
        [0, down ? 0 : 1] + b32(UInt32(code)) + b32(UInt32(repeating)) + b32(UInt32(meta))
    }
    /// A press and its release
    static func tap(_ code: Int) -> [UInt8] { key(code, down: true) + key(code, down: false) }

    /// action: 0 down, 1 up, 2 move. The pointer is "the mouse" (id -1), as with scrcpy's own client.
    static func touch(_ action: Int, x: Int, y: Int, w: Int, h: Int, pressed: Bool, button: Int, buttons: Int) -> [UInt8] {
        [2, UInt8(action)] + b64(UInt64.max) + position(x, y, w, h) + b16(pressed ? 0xFFFF : 0)
            + b32(UInt32(button)) + b32(UInt32(buttons))
    }
    /// h, v: wheel steps (the phone gets at most 16 a message)
    static func scroll(x: Int, y: Int, w: Int, h: Int, dx: Double, dy: Double, buttons: Int) -> [UInt8] {
        func fixed(_ v: Double) -> [UInt8] {
            let f = max(-1, min(1, v / 16))
            let i = max(-0x8000, min(0x7FFF, Int((f * 32768).rounded())))
            return b16(Int(Int16(i)) & 0xFFFF)
        }
        return [3] + position(x, y, w, h) + fixed(dx) + fixed(dy) + b32(UInt32(buttons))
    }
    static func backOrScreenOn(down: Bool) -> [UInt8] { [4, down ? 0 : 1] }
    static let expandNotifications: [UInt8] = [5]
    static let collapsePanels: [UInt8] = [7]
    /// key: 0 = just tell, 1 = press Copy first, 2 = press Cut first
    static func getClipboard(key: Int) -> [UInt8] { [8, UInt8(key)] }
    static func setClipboard(_ text: String, paste: Bool) -> [UInt8] {
        let t = Array(text.utf8.prefix(256 * 1024))
        return [9] + b64(0) + [paste ? 1 : 0] + b32(UInt32(t.count)) + t
    }
    static func displayPower(_ on: Bool) -> [UInt8] { [10, on ? 1 : 0] }
    static let rotate: [UInt8] = [11]
    static func uhidCreate(id: Int, descriptor: [UInt8]) -> [UInt8] {
        [12] + b16(id) + b16(0) + b16(0) + [0] + b16(descriptor.count) + descriptor
    }
    static func uhidInput(id: Int, _ report: [UInt8]) -> [UInt8] { [13] + b16(id) + b16(report.count) + report }
    static func uhidDestroy(id: Int) -> [UInt8] { [14] + b16(id) }
    static func startApp(_ name: String) -> [UInt8] {
        let t = Array(name.utf8.prefix(255))
        return [16, UInt8(t.count)] + t
    }
    static func resizeDisplay(_ w: Int, _ h: Int) -> [UInt8] { [21] + b16(w) + b16(h) }

    // UHID: the keyboard and the mouse the phone is told have been plugged in (app/src/hid/)
    static let keyboardId = 1, mouseId = 2
    static let keyboardDescriptor: [UInt8] = [
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
        0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x75, 0x08, 0x95, 0x01, 0x81, 0x01, 0x05, 0x08, 0x19, 0x01,
        0x29, 0x05, 0x75, 0x01, 0x95, 0x05, 0x91, 0x02, 0x75, 0x03, 0x95, 0x01, 0x91, 0x01, 0x05, 0x07,
        0x19, 0x00, 0x29, 0x65, 0x15, 0x00, 0x25, 0x65, 0x75, 0x08, 0x95, 0x06, 0x81, 0x00, 0xC0,
    ]
    static let mouseDescriptor: [UInt8] = [
        0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x09, 0x01, 0xA1, 0x00, 0x05, 0x09, 0x19, 0x01, 0x29, 0x05,
        0x15, 0x00, 0x25, 0x01, 0x95, 0x05, 0x75, 0x01, 0x81, 0x02, 0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
        0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x03,
        0x81, 0x06, 0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81,
        0x06, 0xC0, 0xC0,
    ]
}

/// A key of the Mac's keyboard (its virtual key code) as Android's key code and as a USB keyboard's
/// usage number. Modifier keys are not in it.
let macKeyToPhone: [UInt16: (android: Int, hid: UInt8)] = [
    0x00: (29, 0x04), 0x0B: (30, 0x05), 0x08: (31, 0x06), 0x02: (32, 0x07), 0x0E: (33, 0x08), 0x03: (34, 0x09),
    0x05: (35, 0x0A), 0x04: (36, 0x0B), 0x22: (37, 0x0C), 0x26: (38, 0x0D), 0x28: (39, 0x0E), 0x25: (40, 0x0F),
    0x2E: (41, 0x10), 0x2D: (42, 0x11), 0x1F: (43, 0x12), 0x23: (44, 0x13), 0x0C: (45, 0x14), 0x0F: (46, 0x15),
    0x01: (47, 0x16), 0x11: (48, 0x17), 0x20: (49, 0x18), 0x09: (50, 0x19), 0x0D: (51, 0x1A), 0x07: (52, 0x1B),
    0x10: (53, 0x1C), 0x06: (54, 0x1D),
    0x12: (8, 0x1E), 0x13: (9, 0x1F), 0x14: (10, 0x20), 0x15: (11, 0x21), 0x17: (12, 0x22), 0x16: (13, 0x23),
    0x1A: (14, 0x24), 0x1C: (15, 0x25), 0x19: (16, 0x26), 0x1D: (7, 0x27),
    0x24: (66, 0x28), 0x35: (111, 0x29), 0x33: (67, 0x2A), 0x30: (61, 0x2B), 0x31: (62, 0x2C),
    0x1B: (69, 0x2D), 0x18: (70, 0x2E), 0x21: (71, 0x2F), 0x1E: (72, 0x30), 0x2A: (73, 0x31),
    0x29: (74, 0x33), 0x27: (75, 0x34), 0x32: (68, 0x35), 0x2B: (55, 0x36), 0x2F: (56, 0x37), 0x2C: (76, 0x38),
    0x7A: (131, 0x3A), 0x78: (132, 0x3B), 0x63: (133, 0x3C), 0x76: (134, 0x3D), 0x60: (135, 0x3E), 0x61: (136, 0x3F),
    0x62: (137, 0x40), 0x64: (138, 0x41), 0x65: (139, 0x42), 0x6D: (140, 0x43), 0x67: (141, 0x44), 0x6F: (142, 0x45),
    0x73: (122, 0x4A), 0x74: (92, 0x4B), 0x75: (112, 0x4C), 0x77: (123, 0x4D), 0x79: (93, 0x4E),
    0x7C: (22, 0x4F), 0x7B: (21, 0x50), 0x7D: (20, 0x51), 0x7E: (19, 0x52),
    0x4C: (66, 0x58),   // the Enter of the number pad
]

/// The modifier keys: Android's key code, the bit in a USB keyboard's report, Android's "meta state" bits
let macModifierToPhone: [UInt16: (android: Int, hidBit: UInt8, meta: Int)] = [
    0x3B: (113, 0x01, 0x1000 | 0x2000), 0x38: (59, 0x02, 0x01 | 0x40), 0x3A: (57, 0x04, 0x02 | 0x10),
    0x3E: (114, 0x10, 0x1000 | 0x4000), 0x3C: (60, 0x20, 0x01 | 0x80), 0x3D: (58, 0x40, 0x02 | 0x20),
]
