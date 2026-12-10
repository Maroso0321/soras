#pragma once
// C interface between the Swift app (Selucid) and its C++ network host (panel_host.cpp).
// Swift fills SLHostInput every tick; the C++ side runs ENet, validates panel requests
// (the host is the final authority) and hands back approved actions for Swift to carry out.

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    // live numbers
    int phoneLinked, streaming, width, height, hdr;
    float fps, mbps, pingMs, lossPct, hostMs;
    // instant settings as they are right now on the Mac
    int fullscreen, hudPref, muted;
    float volume;
    // stream settings reported by the phone
    int haveConfig, cfgWidth, cfgHeight, cfgFps, cfgKbps, model, sizeInch;
    // split screen
    int split, splitWidth, splitHeight;
    int restartPhase;
} SLHostInput;

enum { SL_ACT_FULLSCREEN = 1, SL_ACT_STATUSBAR = 2, SL_ACT_MUTE = 3, SL_ACT_VOLUME = 4, SL_ACT_STREAM = 5 };

typedef struct {
    int type;
    unsigned cardId;          // 0 = no card (e.g. volume while dragging)
    int a, b, c, d, e;        // stream: width, height, fps, kbps, split mode
    float f;                  // volume 0..1
} SLAction;

typedef struct {
    unsigned id, type, status, note, a, b, c, d;
} SLCard;

typedef struct {
    int connected, dirty, width, height, fps, kbps, split;
} SLPreview;

int sl_host_start(void);                                  // 1 on success
void sl_host_update(const SLHostInput* in, double now);   // service network + send packets
int sl_host_next_action(SLAction* out);                   // 1 while there are approved actions
void sl_host_card_status(unsigned id, int status, int note);
int sl_host_card_count(void);
int sl_host_card_at(int index, SLCard* out);
void sl_host_preview(SLPreview* out);
// Host rule: can the status bar beside the notch be shown? (reason: see sl::HudReason)
int sl_host_hud_allowed(int haveConfig, int model, int width, int height, int* reason);

// Selucid's own controls (the glass menu and the menu bar) ask through the same door as a
// network panel: `type` is one of SL_ACT_*, checked by the same rules and given a card.
void sl_host_request(int type, int a, int b, int c, int d, int e, float f);

// What the rules allow right now, for drawing the controls
typedef struct {
    int hudAllowed, hudReason, hudOn, splitAllowed;
} SLRules;
void sl_host_rules(SLRules* out);

#ifdef __cplusplus
}
#endif
