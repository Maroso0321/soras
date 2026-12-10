// Selucid: the first thing that runs. This library is loaded into Moonlight's program before its
// main(); that is the moment Selucid's side (main.swift, selucid_boot) gets ready for the app's launch.
extern void selucid_boot(void);

__attribute__((constructor)) static void selucid_on_load(void) {
    selucid_boot();
}
