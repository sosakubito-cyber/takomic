<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Takomic icon: a takoyaki on a navy wave pattern">
</p>

<h1 align="center">Takomic</h1>

<p align="center">
  <b>Turn your iPhone into a microphone for your Windows PC.</b><br>
  Talk into your phone, and every Windows app hears it as a normal mic.
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6837982623"><img alt="iPhone: App Store" src="https://img.shields.io/badge/iPhone-App%20Store-0D96F6?logo=apple&logoColor=white"></a>
  <a href="https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe"><img alt="Windows: download" src="https://img.shields.io/badge/Windows%2010%2F11-Download-2F5DB3?logo=windows&logoColor=white"></a>
  <a href="LICENSE"><img alt="License: Apache 2.0" src="https://img.shields.io/badge/License-Apache%202.0-D9A441"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.ja.md">日本語</a>
</p>

<p align="center">
  <img src="docs/images/en_welcome.png" width="260" alt="First screen: pair with a PC by scanning a QR code">
  &nbsp;&nbsp;
  <img src="docs/images/en_sending.png" width="260" alt="Sending: the iPhone is the PC's microphone">
</p>

Many desktop PCs have no microphone. Takomic lets the iPhone in your pocket fill that gap: voice typing (`Win + H`), Zoom, Teams, Discord, recorders and games all see it as an ordinary microphone, with no cables and no accounts.

## Features

- **Pair once with a QR code.** No sign-up, no cloud, no VPN. Audio travels only inside your home network.
- **Secure by design.** TLS 1.3 encryption. The PC's certificate fingerprint comes from the QR code and is checked on every connection, and only paired phones can send audio.
- **Keeps going in the background.** Lock the screen or switch apps and the iPhone keeps sending. It resumes by itself after a phone call or another app borrows the mic, and the PC side starts again when you sign in to Windows.
- **Hear the PC on your phone.** Optionally play the PC's sound on the iPhone, or on Bluetooth earphones connected to it.
- **Noise suppression** with iOS voice processing, which also keeps the PC's own sound out of the mic.
- **A takoyaki you can play with.** The switch is a 3D takoyaki: roll it any way with your finger, flick it to spin, tap it to make it hop. Press and hold to turn the mic on or off, so playing never cuts your call.
- **Open source** under the Apache License 2.0.

<p align="center">
  <img src="docs/images/takoyaki.gif" width="220" alt="The 3D takoyaki rolling">
</p>

## Get started

1. **On Windows (10/11, x64):** download [`Takomic.exe`](https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe) and run it. It installs for your user only (no administrator rights), starts with Windows, and shows a QR code.
   - Takomic needs [VB-CABLE](https://vb-cable.com/), a free virtual audio device. If it is missing, Takomic offers to install it with your consent (Windows asks for permission).
   - Allow Takomic through the Windows firewall when asked.
2. **On iPhone (iOS 17+):** install [Takomic from the App Store](https://apps.apple.com/app/id6837982623), tap **Add a PC**, and scan the QR code.
3. **Talk.** Press and hold the takoyaki to start. If a Windows app does not pick it up, choose **CABLE Output** as its microphone.

**Another iPhone later** (a new phone, or a second one): on an iPhone you already use, tap **…** → **Add another iPhone (show QR code)** and scan that screen from Takomic on the new iPhone (iPhone 1.0.4 and Windows 0.2.5 or later). Or right-click the takoyaki icon in the Windows notification area → **Connect a phone (show QR code)**, then scan it from Takomic on the new iPhone. Each QR code works once, for 5 minutes. Remove old phones from **Paired phones…** in the same menu.

**Several PCs:** the iPhone remembers every PC you add (**…** → **Add a PC**). Tap the PC card on the main screen to switch between them (iPhone 1.0.4 or later).

Uninstall from **Settings → Apps** on Windows, or from Takomic's tray menu. All Windows versions are on the [Releases](https://github.com/sosakubito-cyber/takomic/releases) page.

## How it works

```mermaid
flowchart LR
  A["iPhone<br/>Takomic app"] -- "TLS 1.3 WebSocket<br/>48 kHz audio, same Wi-Fi" --> B["Takomic for Windows<br/>(tray app)"]
  B --> C["VB-CABLE<br/>CABLE Input"]
  C --> D["Windows apps record from<br/>CABLE Output"]
```

Windows has no public API for an app to add its own microphone, so Takomic plays the phone's audio into VB-CABLE, and Windows apps record from the other end of that virtual cable. The phone finds the PC with Bonjour (mDNS) and also keeps the addresses from the QR code. The wire protocol is documented in [docs/protocol.md](docs/protocol.md).

## Troubleshooting

| Problem | What to try |
|---|---|
| The iPhone cannot find the PC | Both must be on the same Wi-Fi. Allow Takomic through the Windows firewall. |
| The app says "Sending" but Windows hears nothing | Choose **CABLE Output** as the input device in the Windows app or in Sound settings. Takomic's tray status shows whether audio is arriving. |
| Takomic does not start after a restart | Open Takomic once from the Start menu; it repairs its sign-in task. |
| The PC hears its own sound | Turn on **Noise suppression** in the iPhone app, or use earphones for **Hear the PC**. |

More help: [support page](https://sosakubito-cyber.github.io/takomic/support/) · Privacy: [privacy policy](https://sosakubito-cyber.github.io/takomic/privacy/)

## Build from source

| Part | Folder | Build |
|---|---|---|
| Windows host (C#, .NET 10, WinForms) | `windows/Takomic.Host` | `dotnet publish windows/Takomic.Host -c Release -r win-x64 --self-contained -p:PublishSingleFile=true` |
| iOS app (Swift, SwiftUI, SceneKit) | `ios` | `cd ios && xcodegen generate && open iPhoneMic.xcodeproj` |
| Checks without a phone | Repository root | On Windows, run `dotnet run --project tests/WindowsChecks -c Release` for audio flow, silence, reconnection and timeouts, and `python tests/check_windows_strings.py` for translations. |
| Protocol tests | `tests/fake_phone.py` | acts as a phone against a running host (pair, stream, takeover, wrong pin, wrong secret, audio flow) |
| Takoyaki model and icon | `tools/` | Blender 4.5: `tools/blender_takoyaki.py`, then `tools/export_takoyaki_model.py` for the model. For app icons, run `tools/compose_takoyaki.py` then `tools/export_takoyaki_assets.py` on the renders in `design/blender2`. Use `tools/make_tray_icons.py` for the tray. |
| Web pages | `pages/` | GitHub Pages, published by `.github/workflows/pages.yml` on push |

`legacy/` holds the first prototype (Safari + Tailscale + Python) and is no longer maintained. GitHub Actions builds the Windows exe on every push to `windows/`.

## Status

iPhone and Windows are available. Android is planned. See [docs/product_plan.md](docs/product_plan.md) (Japanese).

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

VB-CABLE is a separate product of VB-Audio Software and is not part of this repository. VB-CABLE is donationware; all participations are welcome.
