# Installing Soras

## Requirements

- **Mac**: Apple Silicon Mac, macOS 26 or later (AV1 needs an M3 or later; on M1 or M2 choose HEVC or H.264 on the phone)
- **Phone**: Android phone (arm64), USB 2.0 or faster data cable
- **PC**: Windows gaming PC with [Apollo](https://github.com/ClassicOldSong/Apollo) installed. Sunshine is not supported. Turn on Apollo's virtual display: in Soras on the phone, **Settings › Video Settings › Use Virtual Display**.

## 1. Install the Mac app

1. Download `Soras-<version>-mac-arm64.dmg` from the release and open it.
2. Drag the `Soras` icon into the `Applications` folder next to it.
3. The first time you open it, macOS says Apple could not verify the app and does not open it.
   - Go to **System Settings › Privacy & Security** and click **Open Anyway** in the Security section near the bottom (it appears for about an hour after you try to open the app).
   - Enter your Mac password and it opens. From then on it opens normally.

## 2. Install the phone app

1. On the phone, download `Soras-<version>-android-arm64.apk` from the release and open it.
2. If asked whether to allow installing unknown apps, allow it for the app that opened the file (your browser, for example).
3. If Play Protect warns about an unknown app, tap **More details › Install anyway**.
   - The APK is signed with Soras's own certificate. Only new versions signed with the same certificate install over it.
   - Certificate fingerprint (SHA-256): `68:e0:a8:72:55:95:77:ab:44:05:ed:9b:53:b0:02:86:1a:87:5d:c5:35:9a:c0:ed:99:17:c5:54:b5:63:e6:f8`

## 3. First connection

1. In Soras on the phone, add your PC and pair with it.
   - PCs can only be added and paired in the Soras phone app; the Mac app shows the PCs saved on the phone.
   - On the same Wi-Fi the PC shows up by itself. If it doesn't, or you connect over Tailscale, tap **+** and enter the PC's IP address (its Tailscale IP when using Tailscale).
   - Enter the PIN shown on the phone in the **PIN** tab of Apollo's web UI.
2. In Soras on the phone, turn on **Settings › Mac connection › Mac connection mode**.
   - If Developer options or USB debugging are off, the app takes you to each screen in turn and comes back by itself once they are on.
3. Connect the Mac and the phone with the cable. When the phone asks "Allow USB debugging?", check **Always allow from this computer** and tap **Allow**.
4. Open Soras on the Mac and click **Connect with Soras for Android**.

## Checking the downloaded files (optional)

Compare with `SHA256SUMS.txt` from the release to make sure the files are not damaged or changed.

```bash
shasum -a 256 Soras-*.dmg Soras-*.apk
```
