<p align="center">
  <img src="Resources/Icon/OpenSound.png" width="112" alt="OpenSound cow logo" />
</p>

<h1 align="center">OpenSound</h1>

<p align="center">
  A native macOS app for controlling Sony Bluetooth headphones and earbuds.
</p>

<p align="center">
  <a href="https://github.com/noppakorn001/OpenSound/actions/workflows/build.yml"><img src="https://github.com/noppakorn001/OpenSound/actions/workflows/build.yml/badge.svg" alt="Build and test" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black.svg" alt="macOS 14 or later" />
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-black.svg" alt="Apple Silicon" />
</p>

OpenSound gives a Mac the everyday controls of Sony's phone app: noise cancelling and ambient sound, equalizer, battery levels, touch controls and device settings. It lives in a compact portrait window and in the Menu Bar.

It is written in Swift, SwiftUI, Objective-C++ and C++ against Apple's own frameworks. There is no web view, Electron, background service or account, and it uses about 45 MB of memory while idle.

> [!NOTE]
> OpenSound is an independent project and is not affiliated with Sony. It is tested on a WF-1000XM4 (firmware 2.3.1). Other models may connect, but their controls are not all verified. See [device support](docs/DEVICE_SUPPORT.md).

## Screenshots

| Sound | Settings | Menu Bar |
|---|---|---|
| <img src="docs/images/sound.png" width="260" alt="Sound tab with battery levels, noise control buttons and a five-band equalizer" /> | <img src="docs/images/settings.png" width="260" alt="Settings tab with connection options and left and right touch controls" /> | <img src="docs/images/menu-bar.png" width="260" alt="Menu Bar panel with battery, noise control and equalizer preset" /> |

The window follows the Mac's light or dark appearance and accent color. Available controls depend on what the connected headphones report.

## Features

- **Noise control:** Noise Cancelling, Ambient Sound and Off, with ambient level and Focus on Voice.
- **Equalizer:** presets the headphones advertise, plus the five-band editor and Clear Bass on supported models.
- **Battery:** left, right and case levels for earbuds, or a single level for headphones. Charging and low battery are marked, and a notification appears when the earbuds or case fall to 20% and 10%.
- **Touch controls:** choose the left and right actions together, then apply them as one verified change.
- **Device settings:** power, playback, voice guidance and other settings appear only when the device advertises them.
- **Menu Bar panel:** battery, noise control, EQ preset, connect and disconnect without opening the window.
- **Automatic reconnect:** reconnects to the last headphones you used after they come back in range or the Mac wakes.

Every change is confirmed by reading the value back from the headphones. Controls whose format is unknown stay hidden or disabled rather than guessed.

## Install

1. Download the latest `.dmg` from [Releases](https://github.com/noppakorn001/OpenSound/releases).
2. Open it and drag **OpenSound** to **Applications**.
3. Pair your headphones in **System Settings → Bluetooth**.
4. Open OpenSound, allow Bluetooth access if macOS asks, and click **Connect**.

The app is ad-hoc signed and not notarized, so Gatekeeper may ask for confirmation on first launch. The [installation guide](docs/INSTALLATION.md) explains this and how to verify the download checksum.

The newest interface may be on `main` before it reaches a release. To use it now, build from source.

## Use

- Take earbuds out of the case, or turn headphones on, before connecting.
- Closing the window keeps OpenSound in the Menu Bar. Click the headphone icon there for quick controls, or **Open OpenSound** to bring the window back.
- To quit and release the Bluetooth control session, click the power button in the Menu Bar panel.
- Turn off **Automatically reconnect** in Settings or the Menu Bar panel if you prefer to connect manually. A manual Disconnect also pauses reconnecting until you connect again.

Audio still plays through macOS as usual. OpenSound only uses the headphones' separate control channel, so it cannot change the Bluetooth audio codec. macOS uses AAC or SBC, not LDAC.

## How it works

```mermaid
flowchart LR
    ui["SwiftUI window<br/>and Menu Bar panel"] <--> model["HeadphoneModel"]
    model <--> bridge["WFBridge<br/>worker thread"]
    bridge <--> transport["WFTransport<br/>IOBluetooth RFCOMM"]
    transport <-- "Sony control channel" --> hp["Headphones"]
```

The app sends small commands over the headphones' Bluetooth control channel, then reads each value back to confirm it changed. All Bluetooth work runs on one background thread, one request at a time, so the window never blocks. [How OpenSound works](docs/ARCHITECTURE.md) has diagrams of connecting, changing a setting, automatic reconnect and the frame format.

## Build from source

Requires an Apple Silicon Mac with macOS 14 or later and Xcode.

```sh
git clone https://github.com/noppakorn001/OpenSound.git
cd OpenSound
bash scripts/build.sh
open dist/OpenSound.app
```

If `xcode-select` points at the Command Line Tools instead of Xcode, the SwiftUI build fails. Prefix the build with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, or switch with `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

Offline checks, as run in CI:

```sh
bash scripts/test.sh
bash scripts/security-test.sh
python3 tests/FeatureCatalogTests.py
python3 tests/SourceExportTests.py
python3 scripts/check-public-privacy.py
```

To build without the Sony product images, run `OPENSOUND_DEVICE_IMAGES=none bash scripts/build.sh`. The [development guide](docs/DEVELOPMENT.md) covers the source layout, hardware tests and release packaging.

## Project layout

| Path | Contents |
|---|---|
| `Sources/App` | SwiftUI window, Menu Bar panel and app state |
| `Sources/Native` | IOBluetooth transport and the Objective-C++ bridge |
| `Sources/Core` | C++ framing and Sony protocol parsing |
| `tests`, `scripts` | Offline tests, build, packaging and privacy checks |
| `docs` | [Architecture](docs/ARCHITECTURE.md), [interface guide](docs/INTERFACE.md), device support, protocol notes and audits |

## Contributing

Bug reports, model reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first. In short:

- Run the offline checks above before opening a pull request.
- Commit with your GitHub no-reply email, and enable the privacy hook with `git config --local core.hooksPath .githooks`.
- For a new model, include the exact model, firmware and the readback evidence. Never include Bluetooth addresses or other personal information.

See also [support](SUPPORT.md), the [code of conduct](CODE_OF_CONDUCT.md), the [security policy](SECURITY.md) and the [missing features audit](docs/MISSING_FEATURES.md).

## License

The code, documentation and cow logo are released under the [MIT license](LICENSE). Adapted upstream code keeps its own licenses, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The Sony product images in `Resources/Devices` and in screenshots are **not** covered by the MIT license, because their redistribution rights are unconfirmed. Read [licensing and artwork](docs/LICENSING.md) before redistributing them.

OpenSound does not include or run any code or assets from Sony's apps. This project is unrelated to other projects named OpenSound, such as [opensound-org/opensound](https://github.com/opensound-org/opensound) and [luckyshot/OpenSound](https://github.com/luckyshot/OpenSound).
