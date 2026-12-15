<div align="center">

# Yupy

**All your music, in one refined player.**

A desktop music player for macOS, Windows, and Linux — with plugin support, downloads and an in-app updater.

[![CI](https://img.shields.io/github/actions/workflow/status/diwakarsingh07/Yupy/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/diwakarsingh07/Yupy/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

</div>

## What is this

Yupy is a desktop music player for macOS, Windows, and Linux, owned and maintained by [diwakarsingh07](https://github.com/diwakarsingh07). It plays your local music and plugin-powered sources in one place.

Yupy is based on [YesPlayMusic](https://github.com/qier222/YesPlayMusic) (GPL-3.0). The app keeps the original design and features, and adds the features listed below.

It **ships with no online music service**: it plays local music out of the box, and online catalogs, playlists, lyrics, comments and so on all come from plugins. Plugins run in a sandbox built into the app; their manifests declare which websites, local app channels and programs they can access.

## Download

Download the package for your system from [Releases](https://github.com/diwakarsingh07/Yupy/releases/latest):

| System | File | Notes |
| --- | --- | --- |
| Windows 10/11 x64 | `-windows-x64-setup.exe` or `-portable.zip` | The installer is not code-signed; if SmartScreen warns, click "More info → Run anyway" |
| Windows 10/11 ARM64 | `-windows-arm64-setup.exe` or `-portable.zip` | For Windows on ARM devices |
| macOS 12+ (Apple Silicon) | `-macos.dmg` | M-series chips |
| macOS 12+ (Intel) | `-macos-x64.dmg` | Separate Intel build |
| Linux x64 / arm64 | `-linux-x64.tar.gz` or `-linux-arm64.tar.gz` | Requires libmpv: `sudo apt install libmpv2` |

## Features

- **Downloads page**: see every downloaded song, play it offline, shuffle the list, check its size and lyrics, or delete a song or all downloads. Each song is saved with its readable name (`Artist - Title [hash]`) and its `.lrc` lyrics, in a folder you choose in Settings → Storage → Download Folder.
- **Download controls in the player**: the mini player bar and the Now Playing bottom bar have a download button next to like and repeat. The button shows a check when the song is saved.
- **In-app updates**: Settings → About → Update now downloads the package for this computer and starts the installer (Windows) or opens the disk image (macOS), without opening a browser. Linux opens the download folder.
- **Glassmorphism**: the whole app uses translucent, blurred surfaces over a soft gradient background. Turn it on or off in Settings → General → Glass effect.
- **Lyrics styling**: choose the lyric style (Classic, Glow, Neon or Outline), size (Small, Medium, Large) and alignment (Left or Center), in addition to the bounce and dance motion.
- **Home sections**: every Home page has built-in **Recently played**, **Similar songs** and **Viral music** sections, in addition to the sections from the current music source.
- **A record-shelf library**: albums stand on a shelf like book spines; songs are grouped by the month they were added, and artists are shown as bubbles.
- **3D Coverflow**: flip through albums, playlists, songs and artists by dragging, scrolling or using the arrow keys.
- **Colors from cover art**: album and Now Playing backgrounds follow the cover's dominant color; choose from 6 accent colors.
- **Now Playing**: lyrics with translations, the play queue, similar songs and comments on one page.
- **Playback**: gapless playback, ReplayGain volume normalization, a 10-band equalizer, and a sleep timer.
- **Local music**: scans your music folders and reads tags, embedded cover art and `.lrc` lyrics.
- **Multiple music sources**: local music and plugins are separate sources; switch by clicking the avatar in the bottom-left corner.
- **System integration**: media keys and Now Playing controls on macOS, Windows and Linux; follows the system proxy.
- **Keyboard control**: shortcuts for common actions, which don't fire while you are typing.

## Installing plugins

**How to install**: Settings → Plugins → Install Plugin. Paste a GitHub repository, Release or `.zip` link, or install from a local folder. If the plugin provides a music source, click or right-click the avatar in the bottom-left corner to switch to it.

**Security**: installing a plugin means running someone else's code on your computer, so only install plugins you trust. Each plugin runs in a QuickJS sandbox with memory and time limits and can only access the websites, local app channels and programs its manifest declares.

## Building from source

Requires Flutter 3.50.1 or later (Dart 3.14).

```sh
git clone https://github.com/diwakarsingh07/Yupy.git
cd Yupy
flutter pub get
flutter run -d macos      # or windows / linux
flutter test
```

Additional requirements per platform:

- **macOS**: Xcode and CocoaPods.
- **Windows**: Visual Studio 2022 with the "Desktop development with C++" workload.
- **Linux**: `sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev liblzma-dev libmpv-dev`.

## Feedback

Report problems and suggestions in [Issues](https://github.com/diwakarsingh07/Yupy/issues).

## License

[GPL-3.0](LICENSE). Yupy is based on [YesPlayMusic](https://github.com/qier222/YesPlayMusic), also GPL-3.0. Third-party components and their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
