#pragma once
// Selucid <-> Control Panel network protocol (ENet, C++17).
//
//   Control Panel (client)  ──ENet──>  Selucid (host, final authority)  ──USB──>  phone  ──>  PC
//
// Every packet is a plain POD struct: fixed-width integers, float and fixed arrays only
// (no pointers, no std::string), so it can be sent as raw bytes and its size checked exactly.
//
// Channels
//   ChannelFast (0): unreliable, sent often. A lost packet does not matter because the next one
//                    (a full snapshot) replaces it. Old/duplicated ones are dropped by `seq`.
//   ChannelSure (1): reliable + ordered. Things that must arrive exactly once: requests and
//                    the host's decided settings.

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace sl {

constexpr std::uint32_t Magic = 0x534C4344;   // "SLCD"
constexpr std::uint32_t Version = 1;
constexpr std::uint16_t Port = 27410;
constexpr int ChannelFast = 0;
constexpr int ChannelSure = 1;
constexpr int ChannelCount = 2;
constexpr int MaxCards = 8;

enum Kind : std::uint32_t {
    KindStatus = 1,    // host -> panel  fast  10 Hz   live numbers (N2)
    KindState = 2,     // host -> panel  sure  on change + 1 Hz   decided settings (N3)
    KindCards = 3,     // host -> panel  fast 5 Hz, sure on change   request cards snapshot (N4)
    KindRequest = 4,   // panel -> host  sure  on click           change request
    KindPreview = 5,   // panel -> host  fast  10 Hz   what the panel user is picking right now (N2)
};

struct Header {
    std::uint32_t magic = Magic;
    std::uint32_t version = Version;
    std::uint32_t kind = 0;
    std::uint32_t seq = 0;   // per kind, increases by 1 for every packet sent
};

// ---- host -> panel ------------------------------------------------------------------------

struct StatusPacket {
    Header h;
    std::uint32_t phoneLinked = 0;   // USB link to the phone is up
    std::uint32_t streaming = 0;     // video frames are arriving
    std::uint32_t width = 0;         // actual stream size
    std::uint32_t height = 0;
    std::uint32_t hdr = 0;
    float fps = 0;
    float mbps = 0;
    float pingMs = 0;
    float lossPct = 0;
    float hostMs = 0;
};
static_assert(sizeof(StatusPacket) == 56, "StatusPacket size");

enum HudReason : std::uint32_t {
    HudOk = 0,
    HudNoConfig = 1,   // phone has not reported its settings yet
    HudOther = 2,      // model "Other" (external display)
    HudNoNotch = 3,    // MacBook Neo
    HudRatio = 4,      // picture taller than 16:10, nothing left beside the notch
};

enum SplitMode : std::uint32_t { SplitOff = 0, SplitNative = 1, SplitHalf = 2 };

enum RestartPhase : std::uint32_t { PhaseIdle = 0, PhaseStopping = 1, PhaseReconnecting = 2 };

struct StatePacket {
    Header h;
    // applied immediately
    std::uint32_t fullscreen = 0;
    std::uint32_t hudOn = 0;
    std::uint32_t hudAllowed = 0;
    std::uint32_t hudReason = HudNoConfig;
    std::uint32_t muted = 0;
    float volume = 1;
    // stream settings currently used by the phone (need a restart to change)
    std::uint32_t haveConfig = 0;
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t fps = 0;
    std::uint32_t bitrateKbps = 0;
    std::uint32_t split = SplitOff;
    // Mac model chosen in the phone settings: 0 Pro, 1 Air, 2 Neo, 3 Other
    std::uint32_t model = 0;
    std::uint32_t sizeInch = 0;
    std::uint32_t splitAllowed = 0;
    std::uint32_t splitWidth = 0;    // pixels of half the screen between notch/menu bar and Dock
    std::uint32_t splitHeight = 0;
    std::uint32_t restartPhase = PhaseIdle;
};
static_assert(sizeof(StatePacket) == 88, "StatePacket size");

enum CardType : std::uint32_t {
    CardFullscreen = 1,
    CardStatusBar = 2,
    CardMute = 3,
    CardVolume = 4,
    CardStream = 5,
};

enum CardStatus : std::uint32_t {
    CardWaiting = 0,
    CardApplying = 1,
    CardDone = 2,
    CardFailed = 3,
};

enum CardNote : std::uint32_t {
    NoteNone = 0,
    NoteNoChange = 1,
    NoteBusy = 2,         // a stream restart is already running
    NoteNotAllowed = 3,   // rejected by the host's rules
    NoteNoPhone = 4,
    NoteTimeout = 5,
};

// One request card. id 0 = empty slot; ids start at 1 and are never reused.
struct CardWire {
    std::uint32_t id = 0;
    std::uint32_t type = 0;
    std::uint32_t status = CardWaiting;
    std::uint32_t note = NoteNone;
    std::uint32_t a = 0;   // meaning depends on type (on/off, width, volume %)
    std::uint32_t b = 0;   // height
    std::uint32_t c = 0;   // fps
    std::uint32_t d = 0;   // bitrate kbps
};
static_assert(sizeof(CardWire) == 32, "CardWire size");

struct CardsPacket {
    Header h;
    std::uint32_t count = 0;
    CardWire slots[MaxCards]{};
};
static_assert(sizeof(CardsPacket) == 16 + 4 + 32 * MaxCards, "CardsPacket size");

// ---- panel -> host ------------------------------------------------------------------------

enum RequestType : std::uint32_t {
    ReqFullscreen = 1,   // a = 0/1
    ReqStatusBar = 2,    // a = 0/1
    ReqMute = 3,         // a = 0/1
    ReqVolume = 4,       // f = 0..1, a = 1 on the final value (slider released)
    ReqStream = 5,       // a = width, b = height, c = fps, d = bitrate kbps, e = SplitMode
};

struct RequestPacket {
    Header h;
    std::uint32_t type = 0;
    std::uint32_t a = 0;
    std::uint32_t b = 0;
    std::uint32_t c = 0;
    std::uint32_t d = 0;
    std::uint32_t e = 0;
    float f = 0;
};
static_assert(sizeof(RequestPacket) == 44, "RequestPacket size");

struct PreviewPacket {
    Header h;
    std::uint32_t dirty = 0;   // panel has unapplied changes
    std::uint32_t width = 0;
    std::uint32_t height = 0;
    std::uint32_t fps = 0;
    std::uint32_t bitrateKbps = 0;
    std::uint32_t split = SplitOff;
};
static_assert(sizeof(PreviewPacket) == 40, "PreviewPacket size");

// ---- validation ---------------------------------------------------------------------------

inline bool HeaderOk(const void* data, std::size_t length, std::uint32_t kind, std::size_t size) {
    if (length != size) return false;
    Header h;
    std::memcpy(&h, data, sizeof(Header));
    return h.magic == Magic && h.version == Version && h.kind == kind;
}

inline std::uint32_t KindOf(const void* data, std::size_t length) {
    if (length < sizeof(Header)) return 0;
    Header h;
    std::memcpy(&h, data, sizeof(Header));
    if (h.magic != Magic || h.version != Version) return 0;
    return h.kind;
}

// Accepts a packet only if its seq is newer than the last one of that kind
// (drops duplicated or late unreliable packets).
inline bool NewerSeq(std::uint32_t seq, std::uint32_t& last) {
    if (last != 0 && seq <= last) return false;
    last = seq;
    return true;
}

inline bool FloatsOk(const StatusPacket& p) {
    return std::isfinite(p.fps) && std::isfinite(p.mbps) && std::isfinite(p.pingMs) &&
           std::isfinite(p.lossPct) && std::isfinite(p.hostMs);
}

}  // namespace sl
