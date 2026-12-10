#!/usr/bin/env python3
"""Fake phone for Soras (Mac): plays the Android Soras app's side of the three USB links,
so the Mac's streaming path can be tried with no phone attached.

  27302  input link   (artemis InputTap.java)  config / stats / settings / browse / end session
  27300  video        (artemis VideoTap.java)  [u32 BE length][u8 flags bit0 = key frame][AV1 temporal unit]
  27301  audio        (artemis AudioTap.java)  "MOONAUD1" u32 rate u32 channels, then [u32 BE length][s16le PCM]

The Mac connects to 127.0.0.1 on those ports (normally adb-forwarded to the phone). With no phone
attached they are free, so this script listens there instead. One fake computer "TEST-PC" with one
app "Desktop"; starting it makes the "phone" stream a looping AV1 test picture.

  python3 tools/fake_phone.py                 # then open Soras and pick the phone connection
  python3 tools/fake_phone.py --streaming     # already "streaming" from the start
  python3 tools/fake_phone.py --port-base 37300   # other ports (testing this script while Soras runs)

stdlib only; needs ffmpeg with libsvtav1 (or another AV1 encoder, --encoder) for the picture.
"""

import argparse
import base64
import json
import math
import os
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

HOST_UUID = "11111111-2222-3333-4444-555555555555"
HOST_NAME = "TEST-PC"
APP_ID = 881448767
APP_NAME = "Desktop"

stop = threading.Event()
log_lock = threading.Lock()
VERBOSE = False


def log(tag, msg):
    with log_lock:
        print(f"{time.strftime('%H:%M:%S')}.{int(time.time() * 1000) % 1000:03d} [{tag:5}] {msg}", flush=True)


def vlog(tag, msg):
    if VERBOSE:
        log(tag, msg)


# MARK: - test picture

# 5x7 glyphs for the few letters the picture needs
FONT = {
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    " ": ["00000"] * 7,
}


def text_panel_ppm(path, lines, scale, pad, bg=(20, 24, 48), fg=(255, 255, 255)):
    """A PPM picture with the lines in big block letters (ffmpeg here has no drawtext)"""
    cols = max(len(l) for l in lines) * 6 - 1
    rows = len(lines) * 8 - 1
    w, h = cols * scale + 2 * pad, rows * scale + 2 * pad
    w += w % 2; h += h % 2
    px = bytearray(bytes(bg) * (w * h))
    for li, line in enumerate(lines):
        x0 = pad + (cols - (len(line) * 6 - 1)) * scale // 2
        y0 = pad + li * 8 * scale
        for ci, ch in enumerate(line):
            g = FONT.get(ch, FONT[" "])
            for gy, row in enumerate(g):
                for gx, bit in enumerate(row):
                    if bit != "1":
                        continue
                    for yy in range(y0 + gy * scale, y0 + (gy + 1) * scale):
                        start = (yy * w + x0 + (ci * 6 + gx) * scale) * 3
                        px[start:start + scale * 3] = bytes(fg) * scale
    with open(path, "wb") as f:
        f.write(b"P6\n%d %d\n255\n" % (w, h))
        f.write(px)
    return w, h


def split_obus(d):
    """[(type, whole bytes, payload start, payload end)] of a low-overhead AV1 stream"""
    out, i = [], 0
    while i < len(d):
        start = i
        h = d[i]
        t = (h >> 3) & 0xF
        ext, has_size = (h >> 2) & 1, (h >> 1) & 1
        i += 1 + ext
        size = len(d) - i
        if has_size:
            size, shift = 0, 0
            while i < len(d):
                b = d[i]; i += 1
                size |= (b & 0x7F) << shift; shift += 7
                if b & 0x80 == 0:
                    break
        end = min(i + size, len(d))
        out.append((t, start, i, end))
        i = end
    return out


def temporal_units(stream):
    """Splits an OBU stream into temporal units (each starts with a temporal delimiter) and finds key frames"""
    tus, cur, key = [], bytearray(), False
    for t, s, p, e in split_obus(stream):
        if t == 2 and cur:
            tus.append((bytes(cur), key)); cur, key = bytearray(), False
        cur += stream[s:e]
        if t in (3, 6) and p < e:
            b = stream[p]
            # (reduced_still_picture_header is 0 from these encoders) show_existing_frame=0, frame_type=KEY_FRAME(0)
            if b & 0x80 == 0 and (b >> 5) & 3 == 0:
                key = True
    if cur:
        tus.append((bytes(cur), key))
    return tus


def run_ffmpeg(args, what):
    try:
        r = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y"] + args,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except FileNotFoundError:
        log("setup", f"ffmpeg not found ({what})")
        return None
    if r.returncode != 0:
        err = r.stderr.decode(errors="replace").strip().splitlines()
        log("setup", f"ffmpeg failed ({what}): {' | '.join(err[-4:])}")
        return None
    return r.stdout


def make_video(a, tmp):
    panel = os.path.join(tmp, "panel.ppm")
    text_panel_ppm(panel, ["SELUMEN TEST", "FAKE PHONE"], scale=max(4, a.height // 72), pad=max(16, a.height // 30))
    frames = max(1, int(round(a.seconds * a.fps)))
    params = f"keyint={a.keyint}:scd=0:pred-struct=1"   # low delay: one shown frame per temporal unit, like a live stream
    enc = ["-c:v", a.encoder]
    if a.encoder == "libsvtav1":
        enc += ["-preset", "10", "-crf", str(a.crf), "-svtav1-params", params]
    else:
        enc += ["-g", str(a.keyint)]
    log("setup", f"encoding {frames} frames {a.width}x{a.height}@{a.fps} with {a.encoder} …")
    t0 = time.time()
    out = run_ffmpeg(["-f", "lavfi", "-i", f"testsrc2=size={a.width}x{a.height}:rate={a.fps}",
                      "-i", panel,
                      "-filter_complex", "[0:v][1:v]overlay=(W-w)/2:(H-h)/2,format=yuv420p",
                      "-frames:v", str(frames)] + enc + ["-f", "obu", "-"], "video")
    if not out:
        return None
    tus = temporal_units(out)
    keys = sum(1 for _, k in tus if k)
    if not tus or not tus[0][1]:
        log("setup", "the encoded stream does not start with a key frame")
        return None
    avg = sum(len(t) for t, _ in tus) // len(tus)
    log("setup", f"{len(tus)} temporal units ({keys} key frames, avg {avg // 1024} KiB = "
                 f"{avg * 8 * a.fps / 1e6:.1f} Mbit/s) in {time.time() - t0:.1f} s")
    return tus


def make_art(tmp):
    panel = os.path.join(tmp, "art.ppm")
    text_panel_ppm(panel, ["TEST"], scale=12, pad=16)
    out = run_ffmpeg(["-f", "lavfi", "-i", "testsrc2=size=360x480:rate=1", "-i", panel,
                      "-filter_complex", "[0:v][1:v]overlay=(W-w)/2:(H-h)/2,format=yuvj420p",
                      "-frames:v", "1", "-c:v", "mjpeg", "-q:v", "4", "-f", "image2pipe", "-"], "art")
    return base64.b64encode(out).decode() if out else None


# MARK: - state shared by the three links

class Phone:
    def __init__(self, a):
        self.a = a
        self.lock = threading.Lock()
        self.streaming = a.streaming
        self.have_config = not a.no_initial_config or a.streaming
        self.width, self.height, self.fps, self.kbps = a.width, a.height, a.fps, a.kbps
        self.running = APP_ID if a.streaming else 0
        self.screen_off = True
        self.stream_gen = 0          # bumped whenever a stream (re)starts: video/audio begin again from a key frame
        self.input_sock = None
        self.out_lock = threading.Lock()
        self.split = 0               # "split screen" as the Mac saved it (message 17), sent back in the config flags
        self.split_size = (0, 0)
        self.clipboard = "FAKE-PC clipboard text"
        self.settings_saved = {"fake_check": False, "fake_list": "60"}
        self.settings_staged = dict(self.settings_saved)
        self.art = None

    # phone -> Mac on the input link
    def send(self, data, what=None, quiet=False):
        with self.out_lock:
            s = self.input_sock
            if s is None:
                return False
            try:
                s.sendall(data)
            except OSError as e:
                log("input", f"send failed: {e}")
                return False
        if what and not quiet:
            log("input", f"-> {what}")
        return True

    def send_config(self):
        with self.lock:
            if not self.have_config:
                return
            flags = 1 | (2 if self.streaming else 0) | (4 if self.a.macos_fullscreen else 0) | ((self.split & 3) << 3)
            if not self.a.old:
                flags |= 0x20   # bit5: knows messages 14 and up
            msg = struct.pack(">BHHHIBBB", 4, self.width, self.height, self.fps, self.kbps, 0, 16, flags)
            what = (f"config {self.width}x{self.height}@{self.fps} {self.kbps} kbps "
                    f"streaming={self.streaming} macosFullScreen={self.a.macos_fullscreen}")
        self.send(msg, what)

    def set_streaming(self, on):
        with self.lock:
            if on and not self.streaming:
                self.stream_gen += 1
            self.streaming = on
            self.have_config = True
        log("phone", f"stream {'started' if on else 'stopped'}")
        self.send_config()

    def send_json(self, kind, obj):
        body = json.dumps(obj, separators=(",", ":")).encode()
        short = {k: v for k, v in obj.items() if k not in ("jpeg", "cats")}
        extra = " (+jpeg)" if "jpeg" in obj else (f" (+{len(obj['cats'])} categories)" if "cats" in obj else "")
        self.send(struct.pack(">BI", kind, len(body)) + body,
                  f"{'browse' if kind == 13 else 'settings'} {json.dumps(short, ensure_ascii=False)}{extra}")

    # MARK: browse (artemis MacBrowse.java)

    def hosts_json(self):
        with self.lock:
            return {"type": "hosts",
                    "hosts": [{"uuid": HOST_UUID, "name": HOST_NAME, "state": "ONLINE", "paired": True,
                               "running": self.running, "address": "192.0.2.10:47989", "mac": True, "vdisplay": False}],
                    "ready": True, "screenOff": self.screen_off, "locked": False, "lockOk": False}

    def browse(self, r):
        op = r.get("op")
        if op == "hosts":
            self.send_json(13, self.hosts_json())
        elif op == "apps":
            out = {"type": "apps", "host": r.get("host", "")}
            if r.get("host") != HOST_UUID:
                out.update(error="no such computer", apps=[])
            else:
                out.update(running=self.running, apps=[{"id": APP_ID, "name": APP_NAME, "hdr": False}])
            self.send_json(13, out)
        elif op == "art":
            out = {"type": "art", "host": r.get("host", ""), "app": r.get("app", 0)}
            if r.get("host") == HOST_UUID and r.get("app") == APP_ID and self.art:
                out["jpeg"] = self.art
            else:
                out["error"] = "no picture"
            self.send_json(13, out)
        elif op == "start":
            out = {"type": "start", "host": r.get("host", ""), "app": r.get("app", 0)}
            app = r.get("app", 0)
            if r.get("host") != HOST_UUID:
                out["result"] = "noComputer"
            elif self.running not in (0, app) and not r.get("quitOther"):
                out.update(result="busy", running=APP_NAME)
            else:
                out["result"] = "started"
            self.send_json(13, out)
            if out["result"] == "started":
                with self.lock:
                    self.running = app
                # like the phone: the stream's Game screen comes up a moment later and says so in its config
                threading.Timer(0.5, lambda: self.send_json(13, self.hosts_json())).start()
                threading.Timer(self.a.start_delay, lambda: self.set_streaming(True)).start()
        elif op == "quit":
            with self.lock:
                self.running = 0
            self.send_json(13, {"type": "quit", "host": r.get("host", ""), "result": "quit"})
            threading.Timer(0.5, lambda: self.send_json(13, self.hosts_json())).start()
        elif op == "screenOff":
            with self.lock:
                self.screen_off = bool(r.get("on", True))
            self.send_json(13, self.hosts_json())
        elif op == "lockOff":
            self.send_json(13, self.hosts_json())
        else:
            self.send_json(13, {"type": "error", "message": f"unknown op {op}"})

    # MARK: settings (artemis preferences/RemoteSettings.java; Mac settings.swift PhoneSettingsModel.receive)

    def settings_screen(self, **extra):
        st, sv = self.settings_staged, self.settings_saved
        dirty = [k for k in st if st[k] != sv[k]]
        items = [
            {"k": "fake_info", "t": "info", "title": "Fake phone", "sum": "tools/fake_phone.py — no real settings here"},
            {"k": "fake_check", "t": "check", "title": "A switch", "sum": "Does nothing", "v": st["fake_check"],
             "dirty": "fake_check" in dirty},
            {"k": "fake_list", "t": "list", "title": "A list", "sum": st["fake_list"], "v": st["fake_list"],
             "e": ["30", "60", "120"], "ev": ["30", "60", "120"], "dirty": "fake_list" in dirty},
        ]
        with self.lock:
            streaming = self.streaming
        o = {"ok": True, "streaming": streaming, "dirty": len(dirty), "restart": False,
             "cats": [{"id": "category_fake", "title": "Fake phone", "items": items}]}
        o.update(extra)
        return o

    def settings(self, r):
        op = r.get("op")
        if op == "close":
            self.send_json(11, {"ok": True, "closed": True})
        elif op == "set":
            k = r.get("key")
            if k in self.settings_staged and "value" in r:
                self.settings_staged[k] = r["value"]
            self.send_json(11, self.settings_screen())
        elif op == "revert":
            self.settings_staged = dict(self.settings_saved)
            self.send_json(11, self.settings_screen())
        elif op == "apply":
            self.settings_saved = dict(self.settings_staged)
            self.send_json(11, self.settings_screen(applied=True, restarted=False, msg="Saved (fake)"))
        elif op in ("open", "action"):
            self.send_json(11, self.settings_screen())
        else:
            self.send_json(11, {"ok": False, "error": f"unknown op {op}"})

    def end_session(self):
        with self.lock:
            was = self.streaming
        # InputTap.java case 12: 1 when a stream runs (then Game quits the app on the PC: 2), else 0
        self.send(bytes([12, 1 if was else 0]), f"endSession result {1 if was else 0}")
        if was:
            def finish():
                self.set_streaming(False)
                with self.lock:
                    self.running = 0
                time.sleep(0.5)
                self.send(bytes([12, 2]), "endSession result 2 (quit on the PC)")
                self.send_json(13, self.hosts_json())
            threading.Timer(self.a.end_seconds, finish).start()


# MARK: - servers

def listen(port):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", port))
    except OSError as e:
        log("setup", f"cannot listen on 127.0.0.1:{port}: {e} (adb forward still set? `adb forward --remove-all`)")
        return None
    s.listen(2)
    s.settimeout(0.5)
    return s


def serve(name, srv, handler):
    """Accept loop: the newest Mac connection wins, like the phone (VideoTap/AudioTap/InputTap serveLoop)"""
    log(name, f"listening on 127.0.0.1:{srv.getsockname()[1]}")
    current = {"s": None}

    def run(c, n):
        try:
            handler(c, n, lambda: current["s"] is c)
        except OSError as e:
            log(name, f"#{n} link error: {e}")
        finally:
            try:
                c.close()
            except OSError:
                pass
            log(name, f"#{n} closed")

    n = 0
    while not stop.is_set():
        try:
            c, _ = srv.accept()
        except socket.timeout:
            continue
        except OSError:
            break
        n += 1
        c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        old, current["s"] = current["s"], c
        if old is not None:
            try:
                old.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        log(name, f"#{n} Mac connected")
        threading.Thread(target=run, args=(c, n), daemon=True).start()
    srv.close()
    if current["s"] is not None:
        try:
            current["s"].shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


def read_exact(c, n):
    buf = bytearray()
    while len(buf) < n:
        try:
            b = c.recv(n - len(buf))
        except socket.timeout:
            if stop.is_set():
                return None
            continue
        if not b:
            return None
        buf += b
    return bytes(buf)


KEY_ACTIONS = {3: "down", 4: "up"}
BUTTONS = {1: "left", 2: "middle", 3: "right", 4: "X1", 5: "X2"}


def input_handler(phone):
    def handle(c, n, is_current):
        c.settimeout(0.5)
        with phone.out_lock:
            phone.input_sock = c
        phone.send_config()   # InputTap.serveClient: the last config goes to every new Mac connection
        moves = [0, 0, 0, time.time()]
        last_pad = {}
        try:
            while not stop.is_set() and is_current():
                h = read_exact(c, 1)
                if h is None:
                    return
                t = h[0]
                if t == 1:
                    action, mods, key = struct.unpack(">BBH", read_exact(c, 4) or b"\0" * 4)
                    log("input", f"<- key {KEY_ACTIONS.get(action, action)} vk=0x{key & 0xFF:02X} mods=0x{mods:02X}")
                elif t == 2:
                    dx, dy = struct.unpack(">hh", read_exact(c, 4) or b"\0" * 4)
                    moves[0] += 1; moves[1] += dx; moves[2] += dy
                    if time.time() - moves[3] >= 1:
                        log("input", f"<- mouse move x{moves[0]} (sum dx={moves[1]} dy={moves[2]})")
                        moves[:] = [0, 0, 0, time.time()]
                elif t == 3:
                    action, b = struct.unpack(">BB", read_exact(c, 2) or b"\0\0")
                    log("input", f"<- mouse {BUTTONS.get(b, b)} {'press' if action == 7 else 'release' if action == 8 else action}")
                elif t in (4, 7):
                    (amt,) = struct.unpack(">h", read_exact(c, 2) or b"\0\0")
                    vlog("input", f"<- {'scroll' if t == 4 else 'hscroll'} {amt}")
                elif t == 5:
                    p = struct.unpack(">BHIBBhhhh", read_exact(c, 17) or b"\0" * 17)
                    if VERBOSE or last_pad.get(p[0], (None,))[2:4] != p[2:4]:
                        log("input", f"<- gamepad #{p[0]} mask=0x{p[1]:X} buttons=0x{p[2]:X} lt={p[3]} rt={p[4]}")
                    last_pad[p[0]] = p
                elif t == 6:
                    p = struct.unpack(">BHBIH", read_exact(c, 10) or b"\0" * 10)
                    log("input", f"<- gamepad arrival #{p[0]} mask=0x{p[1]:X} type={p[2]} supported=0x{p[3]:X} caps=0x{p[4]:X}")
                elif t == 8:
                    w, hh, fps, kbps = struct.unpack(">HHHI", read_exact(c, 10) or b"\0" * 10)
                    log("input", f"<- apply stream {w}x{hh}@{fps} {kbps} kbps")
                    with phone.lock:
                        phone.width, phone.height, phone.fps, phone.kbps = w, hh, fps, kbps
                        live = phone.streaming
                    if live:   # the phone restarts its stream with them (Game.restartForMac): off, and on again
                        log("phone", "(restart: the stream stops for a moment; the picture stays the pre-encoded one)")
                        def again():
                            phone.set_streaming(False)
                            phone.send_config()
                            time.sleep(phone.a.restart_seconds)
                            phone.set_streaming(True)
                            phone.send_config()
                        threading.Thread(target=again, daemon=True).start()
                elif t == 9:
                    read_exact(c, 1)
                    log("input", "<- status bar (old Selucid; ignored)")
                elif t in (11, 13):
                    (ln,) = struct.unpack(">I", read_exact(c, 4) or b"\0" * 4)
                    if ln > 1 << 20:
                        log("input", f"<- message {t} too long ({ln}): closing, like the phone")
                        return
                    body = read_exact(c, ln) if ln else b""
                    try:
                        r = json.loads(body or b"{}")
                    except ValueError:
                        log("input", f"<- {'settings' if t == 11 else 'browse'} bad JSON: {body[:80]!r}")
                        continue
                    log("input", f"<- {'settings' if t == 11 else 'browse'} {json.dumps(r, ensure_ascii=False)}")
                    (phone.settings if t == 11 else phone.browse)(r)
                elif t == 12:
                    log("input", "<- endSession")
                    phone.end_session()
                elif t == 14:
                    x, y, w, hh = struct.unpack(">HHHH", read_exact(c, 8) or b"\0" * 8)
                    phone.pointer_count = getattr(phone, "pointer_count", 0) + 1
                    if phone.pointer_count % 40 == 1 or VERBOSE:
                        log("input", f"<- pointer at {x},{y} of {w}x{hh}")
                elif t == 15:
                    (ln,) = struct.unpack(">I", read_exact(c, 4) or b"\0" * 4)
                    body = read_exact(c, ln) if ln else b""
                    phone.clipboard = (body or b"").decode("utf-8", "replace")
                    log("input", f"<- clipboard text ({ln} bytes): {phone.clipboard[:60]!r}")
                    phone.send(struct.pack(">BB", 16, 1), "clipboard taken")
                elif t == 16:
                    log("input", "<- clipboard?")
                    body = phone.clipboard.encode("utf-8")
                    phone.send(struct.pack(">BI", 15, len(body)) + body, f"clipboard text {phone.clipboard[:40]!r}")
                elif t == 17:
                    mode, w, hh = struct.unpack(">BHH", read_exact(c, 5) or b"\0" * 5)
                    log("input", f"<- split mode={mode} half screen={w}x{hh}")
                    with phone.lock:
                        phone.split_size = (w, hh)
                        changed = mode <= 2 and mode != phone.split
                        if mode <= 2:
                            phone.split = mode
                    if changed:
                        phone.send_config()
                else:
                    log("input", f"<- unknown message type {t}: closing, like the phone")
                    return
        finally:
            with phone.out_lock:
                if phone.input_sock is c:
                    phone.input_sock = None
    return handle


def stats_loop(phone):
    """Once a second while streaming: messages 10 + 3 (InputTap.sendStats) so the Mac's status line has numbers"""
    while not stop.wait(1):
        with phone.lock:
            live = phone.streaming
            fps = phone.fps
        if live and phone.input_sock is not None:
            phone.send(struct.pack(">BHH", 10, 2, 9) + struct.pack(">BHHHHHB", 3, 1, 0, 4, fps, 0, 1),
                       "stats", quiet=not VERBOSE)


def video_handler(phone, tus):
    def handle(c, n, is_current):
        c.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 * 1024 * 1024)
        c.settimeout(5)   # a Mac that stopped reading: give up instead of blocking forever
        gen, i, sent, t_next, counted = None, 0, 0, 0.0, time.time()
        while not stop.is_set() and is_current():
            with phone.lock:
                live, g, fps = phone.streaming, phone.stream_gen, phone.a.fps
            if not live or not tus:
                # the phone holds the connection and sends nothing until a stream runs (the Mac
                # gives up after 3 s without a frame and connects again)
                gen = None
                time.sleep(0.05)
                continue
            if gen != g:
                gen, i, t_next = g, 0, time.monotonic()   # a new stream (or a new Mac) starts at a key frame
                sent, counted = 0, time.time()
                log("video", f"#{n} sending frames from a key frame")
            data, key = tus[i]
            c.sendall(struct.pack(">IB", len(data), 1 if key else 0) + data)
            sent += 1
            i = (i + 1) % len(tus)
            t_next += 1.0 / fps
            now = time.monotonic()
            if t_next > now:
                time.sleep(t_next - now)
            elif now - t_next > 0.25:
                t_next = now   # fell behind (the Mac reads slowly): no burst to catch up
            if time.time() - counted >= 5:
                log("video", f"#{n} {sent / (time.time() - counted):.1f} fps sent")
                sent, counted = 0, time.time()
    return handle


def audio_handler(phone):
    rate, ch, ms = 48000, 2, 5

    def handle(c, n, is_current):
        c.settimeout(5)
        c.sendall(b"MOONAUD1" + struct.pack(">II", rate, ch))
        log("audio", f"#{n} -> hello MOONAUD1 {rate} Hz {ch} ch")
        frames = rate * ms // 1000
        silence = bytes(frames * ch * 2)
        phase, t_next, was = 0.0, time.monotonic(), False
        while not stop.is_set() and is_current():
            with phone.lock:
                live = phone.streaming
            if not live:
                was = False
                time.sleep(0.05)
                continue
            if not was:
                was, t_next = True, time.monotonic()
                log("audio", f"#{n} sending {'a 440 Hz tone' if phone.a.tone else 'silence'} ({ms} ms packets)")
            if phone.a.tone:
                pcm = bytearray()
                for _ in range(frames):
                    v = int(3000 * math.sin(phase)); phase += 2 * math.pi * 440 / rate
                    pcm += struct.pack("<hh", v, v)
                pcm = bytes(pcm)
                phase %= 2 * math.pi
            else:
                pcm = silence
            c.sendall(struct.pack(">I", len(pcm)) + pcm)
            t_next += ms / 1000
            now = time.monotonic()
            if t_next > now:
                time.sleep(t_next - now)
            elif now - t_next > 0.2:
                t_next = now
    return handle


def main():
    global VERBOSE
    ap = argparse.ArgumentParser(description="Plays the Soras phone app over 127.0.0.1:27300-27302 for the Mac app.")
    ap.add_argument("--port-base", type=int, default=27300, help="video port; audio = +1, input = +2 (default 27300)")
    ap.add_argument("--size", default="1920x1080", help="picture size (default 1920x1080)")
    ap.add_argument("--fps", type=int, default=60)
    ap.add_argument("--kbps", type=int, default=20000, help="bitrate the config message reports (default 20000)")
    ap.add_argument("--seconds", type=float, default=4, help="length of the looped clip (default 4)")
    ap.add_argument("--keyint", type=int, default=60, help="frames between key frames (default 60)")
    ap.add_argument("--crf", type=int, default=35, help="libsvtav1 quality (default 35)")
    ap.add_argument("--encoder", default="libsvtav1", help="ffmpeg AV1 encoder (the Mac only takes AV1)")
    ap.add_argument("--no-video", action="store_true", help="accept the video link but send no frames")
    ap.add_argument("--tone", action="store_true", help="a quiet 440 Hz tone instead of silence")
    ap.add_argument("--streaming", action="store_true", help="already streaming when the Mac connects")
    ap.add_argument("--start-delay", type=float, default=1.0, help="seconds from 'started' to streaming=true (default 1)")
    ap.add_argument("--no-initial-config", action="store_true",
                    help="no config message until a stream starts (a freshly opened phone app; the Mac then finds it after ~1.6 s)")
    ap.add_argument("--macos-fullscreen", action="store_true", help="config flag bit2: macOS full screen style")
    ap.add_argument("--old", action="store_true", help="an older phone app: no bit5 in the config flags (messages 14+ end the link)")
    ap.add_argument("--restart-seconds", type=float, default=2.0, help="how long a restart (apply stream) takes (default 2)")
    ap.add_argument("--end-seconds", type=float, default=2.0, help="how long ending the session takes (default 2)")
    ap.add_argument("-v", "--verbose", action="store_true", help="also log every scroll, gamepad state and stats message")
    a = ap.parse_args()
    VERBOSE = a.verbose
    try:
        a.width, a.height = (int(x) for x in a.size.lower().split("x"))
    except ValueError:
        ap.error("--size is WIDTHxHEIGHT")

    def on_signal(sig, _):
        if not stop.is_set():
            log("main", f"{signal.Signals(sig).name}: stopping")
        stop.set()
    signal.signal(signal.SIGINT, on_signal)
    signal.signal(signal.SIGTERM, on_signal)

    phone = Phone(a)
    with tempfile.TemporaryDirectory(prefix="fake_phone_") as tmp:
        tus = None if a.no_video else make_video(a, tmp)
        if not a.no_video and not tus:
            log("setup", "no picture: the video link will stay silent")
        phone.art = make_art(tmp)
    if stop.is_set():
        return 0

    socks = [listen(a.port_base + k) for k in (2, 0, 1)]   # input, video, audio
    if None in socks:
        for s in socks:
            if s is not None:
                s.close()
        return 1
    threads = [
        threading.Thread(target=serve, args=("input", socks[0], input_handler(phone)), daemon=True),
        threading.Thread(target=serve, args=("video", socks[1], video_handler(phone, tus)), daemon=True),
        threading.Thread(target=serve, args=("audio", socks[2], audio_handler(phone)), daemon=True),
        threading.Thread(target=stats_loop, args=(phone,), daemon=True),
    ]
    for t in threads:
        t.start()
    log("main", f"fake phone up: computer {HOST_NAME} ({HOST_UUID}), app {APP_NAME} ({APP_ID}); "
                f"streaming={phone.streaming}. Ctrl-C to stop.")
    while not stop.wait(0.5):
        pass
    for t in threads:
        t.join(timeout=2)
    log("main", "stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
