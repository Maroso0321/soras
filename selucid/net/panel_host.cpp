// Selucid network host: talks to the Control Panel over ENet.
// The host (this side) owns every final decision (N3): it checks each request against its rules
// and the current state, gives it a card with a never-reused id (N4), and only then lets the
// Swift side carry it out. Results are sent back to the panel as State / Cards packets.

#include "selucid_net.h"

#include <enet/enet.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

#include "../../common/protocol.h"

namespace {

struct Card {
    sl::CardWire wire;
    double removeAt = 0;   // finished cards stay visible for a moment, then disappear
};

struct Host {
    ENetHost* host = nullptr;
    ENetPeer* panel = nullptr;
    bool started = false;

    std::uint32_t nextCardId = 1;   // 0 means "empty", ids are never reused
    Card cards[sl::MaxCards]{};

    std::vector<SLAction> actions;
    SLHostInput in{};
    double now = 0;

    std::uint32_t seqStatus = 0, seqState = 0, seqCards = 0;
    std::uint32_t lastReqSeq = 0, lastPreviewSeq = 0;
    double nextStatus = 0, nextState = 0, nextCards = 0;
    sl::StatePacket lastSentState{};
    bool cardsChanged = false;

    sl::PreviewPacket preview{};
    double previewAt = -100;
};

Host g;

// ---- host rules (N3) ------------------------------------------------------------------------

// The status display is drawn by Selucid itself over the picture (any position), so nothing forbids it
// any more. (It used to need an empty notch strip: a notched model and a picture of 16:10 or wider.)
bool HudAllowed(const SLHostInput&, std::uint32_t& reason) {
    reason = sl::HudOk;
    return true;
}

bool SplitAllowed(const SLHostInput& s) {
    return s.haveConfig && s.model != 3 && s.splitWidth > 0 && s.splitHeight > 0;
}

int Even(int v) { return v / 2 * 2; }

// ---- cards (N4) -----------------------------------------------------------------------------

std::uint32_t NewCard(std::uint32_t type, std::uint32_t a = 0, std::uint32_t b = 0,
                      std::uint32_t c = 0, std::uint32_t d = 0) {
    int slot = -1;
    for (int i = 0; i < sl::MaxCards; i++) {
        if (g.cards[i].wire.id == 0) { slot = i; break; }
    }
    if (slot < 0) {   // full: reuse the oldest finished card's slot (its id is gone for good)
        std::uint32_t oldest = 0;
        for (int i = 0; i < sl::MaxCards; i++) {
            const auto& w = g.cards[i].wire;
            bool finished = w.status == sl::CardDone || w.status == sl::CardFailed;
            if (finished && (slot < 0 || w.id < oldest)) { slot = i; oldest = w.id; }
        }
    }
    if (slot < 0) return 0;   // every card still running: refuse
    Card& c2 = g.cards[slot];
    c2 = Card{};
    c2.wire.id = g.nextCardId++;
    c2.wire.type = type;
    c2.wire.status = sl::CardWaiting;
    c2.wire.a = a; c2.wire.b = b; c2.wire.c = c; c2.wire.d = d;
    g.cardsChanged = true;
    return c2.wire.id;
}

Card* FindCard(std::uint32_t id) {
    if (id == 0) return nullptr;
    for (auto& c : g.cards) {
        if (c.wire.id == id) return &c;
    }
    return nullptr;
}

void SetCard(std::uint32_t id, std::uint32_t status, std::uint32_t note) {
    Card* c = FindCard(id);
    if (c == nullptr) return;
    c->wire.status = status;
    c->wire.note = note;
    if (status == sl::CardDone || status == sl::CardFailed) c->removeAt = g.now + 4.0;
    g.cardsChanged = true;
}

void ExpireCards() {
    for (auto& c : g.cards) {
        if (c.wire.id != 0 && c.removeAt > 0 && g.now >= c.removeAt) {
            c = Card{};
            g.cardsChanged = true;
        }
    }
}

void ClearCards() {
    for (auto& c : g.cards) c = Card{};
    g.cardsChanged = true;
}

// ---- requests -------------------------------------------------------------------------------

void Approve(int type, std::uint32_t cardId, int a = 0, int b = 0, int c = 0, int d = 0, int e = 0, float f = 0) {
    SLAction act{};
    act.type = type; act.cardId = cardId;
    act.a = a; act.b = b; act.c = c; act.d = d; act.e = e; act.f = f;
    g.actions.push_back(act);
    if (cardId != 0) SetCard(cardId, sl::CardApplying, sl::NoteNone);
}

void HandleRequest(const sl::RequestPacket& r) {
    const SLHostInput& s = g.in;
    switch (r.type) {
        case sl::ReqFullscreen: {
            std::uint32_t id = NewCard(sl::CardFullscreen, r.a ? 1 : 0);
            if (id == 0) return;
            if ((r.a != 0) == (s.fullscreen != 0)) { SetCard(id, sl::CardDone, sl::NoteNoChange); return; }
            Approve(SL_ACT_FULLSCREEN, id, r.a ? 1 : 0);
            break;
        }
        case sl::ReqStatusBar: {
            std::uint32_t id = NewCard(sl::CardStatusBar, r.a ? 1 : 0);
            if (id == 0) return;
            std::uint32_t reason = 0;
            if (r.a != 0 && !HudAllowed(s, reason)) { SetCard(id, sl::CardFailed, sl::NoteNotAllowed); return; }
            Approve(SL_ACT_STATUSBAR, id, r.a ? 1 : 0);
            break;
        }
        case sl::ReqMute: {
            std::uint32_t id = NewCard(sl::CardMute, r.a ? 1 : 0);
            if (id == 0) return;
            Approve(SL_ACT_MUTE, id, r.a ? 1 : 0);
            break;
        }
        case sl::ReqVolume: {
            if (!std::isfinite(r.f)) return;
            float v = std::clamp(r.f, 0.0f, 1.0f);
            std::uint32_t id = 0;
            if (r.a != 0) {   // only the final value (slider released) gets a card
                id = NewCard(sl::CardVolume, (std::uint32_t)(v * 100 + 0.5f));
            }
            Approve(SL_ACT_VOLUME, id, 0, 0, 0, 0, 0, v);
            break;
        }
        case sl::ReqStream: {
            int w = (int)r.a, h = (int)r.b, fps = (int)r.c, kbps = (int)r.d, split = (int)r.e;
            if (split == (int)sl::SplitNative || split == (int)sl::SplitHalf) {
                // the host, not the panel, knows the real screen: it decides the size
                w = s.splitWidth; h = s.splitHeight;
                // (rounded as the phone and the controls round it: to the nearest even number)
                if (split == (int)sl::SplitHalf) { w = (int)std::lround(w / 4.0) * 2; h = (int)std::lround(h / 4.0) * 2; }
            }
            std::uint32_t id = NewCard(sl::CardStream, (std::uint32_t)std::max(w, 0), (std::uint32_t)std::max(h, 0),
                                       (std::uint32_t)std::max(fps, 0), (std::uint32_t)std::max(kbps, 0));
            if (id == 0) return;
            if (!s.phoneLinked || !s.haveConfig) { SetCard(id, sl::CardFailed, sl::NoteNoPhone); return; }
            if (s.restartPhase != sl::PhaseIdle) { SetCard(id, sl::CardFailed, sl::NoteBusy); return; }
            if (split < 0 || split > (int)sl::SplitHalf || (split != (int)sl::SplitOff && !SplitAllowed(s))) {
                SetCard(id, sl::CardFailed, sl::NoteNotAllowed); return;
            }
            if (w < 320 || h < 240 || w > 7680 || h > 4320 || (w & 1) || (h & 1) ||
                fps < 10 || fps > 240 || kbps < 1000 || kbps > 500000) {
                SetCard(id, sl::CardFailed, sl::NoteNotAllowed); return;
            }
            if (w == s.cfgWidth && h == s.cfgHeight && fps == s.cfgFps && kbps == s.cfgKbps && split == s.split) {
                SetCard(id, sl::CardDone, sl::NoteNoChange); return;
            }
            Approve(SL_ACT_STREAM, id, w, h, fps, kbps, split);
            break;
        }
        default:
            break;
    }
}

void Receive(const ENetEvent& e) {
    const void* data = e.packet->data;
    std::size_t len = e.packet->dataLength;
    switch (sl::KindOf(data, len)) {
        case sl::KindRequest: {
            if (!sl::HeaderOk(data, len, sl::KindRequest, sizeof(sl::RequestPacket))) return;
            sl::RequestPacket r;
            std::memcpy(&r, data, sizeof r);
            if (!sl::NewerSeq(r.h.seq, g.lastReqSeq) || !std::isfinite(r.f)) return;
            HandleRequest(r);
            break;
        }
        case sl::KindPreview: {
            if (!sl::HeaderOk(data, len, sl::KindPreview, sizeof(sl::PreviewPacket))) return;
            sl::PreviewPacket p;
            std::memcpy(&p, data, sizeof p);
            if (!sl::NewerSeq(p.h.seq, g.lastPreviewSeq)) return;
            g.preview = p;
            g.previewAt = g.now;
            break;
        }
        default:
            break;   // unknown or malformed: ignore
    }
}

// ---- sending --------------------------------------------------------------------------------

template <typename T>
void Send(const T& packet, int channel) {
    if (g.panel == nullptr) return;
    ENetPacket* p = enet_packet_create(&packet, sizeof(T), channel == sl::ChannelSure ? ENET_PACKET_FLAG_RELIABLE : 0);
    enet_peer_send(g.panel, (enet_uint8)channel, p);
}

sl::StatePacket MakeState() {
    const SLHostInput& s = g.in;
    sl::StatePacket p{};
    p.h.kind = sl::KindState;
    std::uint32_t reason = 0;
    bool allowed = HudAllowed(s, reason);
    p.fullscreen = s.fullscreen ? 1 : 0;
    p.hudAllowed = allowed ? 1 : 0;
    p.hudReason = reason;
    p.hudOn = (allowed && s.hudPref) ? 1 : 0;
    p.muted = s.muted ? 1 : 0;
    p.volume = std::isfinite(s.volume) ? s.volume : 1.0f;
    p.haveConfig = s.haveConfig ? 1 : 0;
    p.width = (std::uint32_t)std::max(s.cfgWidth, 0);
    p.height = (std::uint32_t)std::max(s.cfgHeight, 0);
    p.fps = (std::uint32_t)std::max(s.cfgFps, 0);
    p.bitrateKbps = (std::uint32_t)std::max(s.cfgKbps, 0);
    p.split = (std::uint32_t)std::max(s.split, 0);
    p.model = (std::uint32_t)std::max(s.model, 0);
    p.sizeInch = (std::uint32_t)std::max(s.sizeInch, 0);
    p.splitAllowed = SplitAllowed(s) ? 1 : 0;
    p.splitWidth = (std::uint32_t)std::max(s.splitWidth, 0);
    p.splitHeight = (std::uint32_t)std::max(s.splitHeight, 0);
    p.restartPhase = (std::uint32_t)std::max(s.restartPhase, 0);
    return p;
}

bool SameState(const sl::StatePacket& a, const sl::StatePacket& b) {
    return std::memcmp(reinterpret_cast<const char*>(&a) + sizeof(sl::Header),
                       reinterpret_cast<const char*>(&b) + sizeof(sl::Header),
                       sizeof(sl::StatePacket) - sizeof(sl::Header)) == 0;
}

void SendPeriodic() {
    if (g.panel == nullptr) return;
    const SLHostInput& s = g.in;

    if (g.now >= g.nextStatus) {   // 10 Hz, unreliable: a lost one is replaced 100 ms later
        g.nextStatus = g.now + 0.1;
        sl::StatusPacket p{};
        p.h.kind = sl::KindStatus;
        p.h.seq = ++g.seqStatus;
        p.phoneLinked = s.phoneLinked ? 1 : 0;
        p.streaming = s.streaming ? 1 : 0;
        p.width = (std::uint32_t)std::max(s.width, 0);
        p.height = (std::uint32_t)std::max(s.height, 0);
        p.hdr = s.hdr ? 1 : 0;
        p.fps = s.fps; p.mbps = s.mbps; p.pingMs = s.pingMs; p.lossPct = s.lossPct; p.hostMs = s.hostMs;
        if (sl::FloatsOk(p)) Send(p, sl::ChannelFast);
    }

    sl::StatePacket st = MakeState();   // reliable: on every change, and once a second anyway
    if (!SameState(st, g.lastSentState) || g.now >= g.nextState) {
        g.nextState = g.now + 1.0;
        st.h.seq = ++g.seqState;
        Send(st, sl::ChannelSure);
        g.lastSentState = st;
    }

    if (g.cardsChanged || g.now >= g.nextCards) {   // full snapshot: 5 Hz unreliable, and reliable on every change
        bool changed = g.cardsChanged;
        g.nextCards = g.now + 0.2;
        g.cardsChanged = false;
        sl::CardsPacket p{};
        p.h.kind = sl::KindCards;
        p.h.seq = ++g.seqCards;
        for (const auto& c : g.cards) {
            if (c.wire.id != 0) p.slots[p.count++] = c.wire;
        }
        // A change (new card, result) must not be lost; the periodic copy may be.
        Send(p, changed ? sl::ChannelSure : sl::ChannelFast);
    }
}

}  // namespace

// ---- C interface ----------------------------------------------------------------------------

extern "C" int sl_host_start(void) {
    if (g.started) return 1;
    if (enet_initialize() != 0) { std::printf("Selucid: enet_initialize failed\n"); return 0; }
    ENetAddress addr{};
    addr.host = ENET_HOST_ANY;   // the panel may run on this Mac or on another one
    addr.port = sl::Port;
    g.host = enet_host_create(&addr, 4, sl::ChannelCount, 0, 0);
    if (g.host == nullptr) { std::printf("Selucid: cannot listen on UDP %d\n", sl::Port); return 0; }
    g.started = true;
    return 1;
}

extern "C" void sl_host_update(const SLHostInput* in, double now) {
    if (in == nullptr) return;
    g.in = *in;
    g.now = now;
    if (!g.started) {   // no network (port busy): Selucid's own controls still work
        ExpireCards();
        return;
    }
    ENetEvent e;
    while (enet_host_service(g.host, &e, 0) > 0) {
        switch (e.type) {
            case ENET_EVENT_TYPE_CONNECT:
                if (g.panel != nullptr) {   // one panel at a time
                    enet_peer_disconnect_now(e.peer, 0);
                    break;
                }
                g.panel = e.peer;
                // lost-connection detection within ~5 s (N1)
                enet_peer_timeout(e.peer, 32, 1500, 5000);
                g.lastReqSeq = 0; g.lastPreviewSeq = 0;
                g.lastSentState = sl::StatePacket{};
                g.nextStatus = g.nextState = g.nextCards = 0;
                g.preview = sl::PreviewPacket{};
                ClearCards();   // a new session starts clean
                std::printf("Selucid: panel connected\n");
                break;
            case ENET_EVENT_TYPE_RECEIVE:
                if (e.peer == g.panel) Receive(e);
                enet_packet_destroy(e.packet);
                break;
            case ENET_EVENT_TYPE_DISCONNECT:
                if (e.peer == g.panel) {
                    g.panel = nullptr;
                    g.preview = sl::PreviewPacket{};
                    std::printf("Selucid: panel left\n");
                }
                break;
            default:
                break;
        }
    }
    ExpireCards();
    SendPeriodic();
    enet_host_flush(g.host);
}

extern "C" int sl_host_next_action(SLAction* out) {
    if (g.actions.empty() || out == nullptr) return 0;
    *out = g.actions.front();
    g.actions.erase(g.actions.begin());
    return 1;
}

extern "C" void sl_host_card_status(unsigned id, int status, int note) {
    SetCard(id, (std::uint32_t)status, (std::uint32_t)note);
}

extern "C" int sl_host_card_count(void) {
    int n = 0;
    for (const auto& c : g.cards) {
        if (c.wire.id != 0) n++;
    }
    return n;
}

extern "C" int sl_host_card_at(int index, SLCard* out) {
    int n = 0;
    for (const auto& c : g.cards) {
        if (c.wire.id == 0) continue;
        if (n++ == index) {
            *out = SLCard{c.wire.id, c.wire.type, c.wire.status, c.wire.note, c.wire.a, c.wire.b, c.wire.c, c.wire.d};
            return 1;
        }
    }
    return 0;
}

extern "C" void sl_host_preview(SLPreview* out) {
    if (out == nullptr) return;
    bool fresh = g.panel != nullptr && g.now - g.previewAt < 1.0;
    out->connected = g.panel != nullptr ? 1 : 0;
    out->dirty = fresh ? (int)g.preview.dirty : 0;
    out->width = (int)g.preview.width;
    out->height = (int)g.preview.height;
    out->fps = (int)g.preview.fps;
    out->kbps = (int)g.preview.bitrateKbps;
    out->split = (int)g.preview.split;
}

extern "C" int sl_host_hud_allowed(int haveConfig, int model, int width, int height, int* reason) {
    SLHostInput s{};
    s.haveConfig = haveConfig; s.model = model; s.cfgWidth = width; s.cfgHeight = height;
    std::uint32_t r = 0;
    bool ok = HudAllowed(s, r);
    if (reason != nullptr) *reason = (int)r;
    return ok ? 1 : 0;
}

extern "C" void sl_host_request(int type, int a, int b, int c, int d, int e, float f) {
    if (!std::isfinite(f)) return;
    sl::RequestPacket r{};
    r.type = (std::uint32_t)type;   // SL_ACT_* and sl::RequestType use the same numbers
    r.a = (std::uint32_t)std::max(a, 0); r.b = (std::uint32_t)std::max(b, 0);
    r.c = (std::uint32_t)std::max(c, 0); r.d = (std::uint32_t)std::max(d, 0);
    r.e = (std::uint32_t)std::max(e, 0); r.f = f;
    HandleRequest(r);
}

extern "C" void sl_host_rules(SLRules* out) {
    if (out == nullptr) return;
    std::uint32_t reason = 0;
    bool allowed = HudAllowed(g.in, reason);
    out->hudAllowed = allowed ? 1 : 0;
    out->hudReason = (int)reason;
    out->hudOn = (allowed && g.in.hudPref) ? 1 : 0;
    out->splitAllowed = SplitAllowed(g.in) ? 1 : 0;
}
