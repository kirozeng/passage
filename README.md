# Passage

**English** · [简体中文](README.zh-CN.md)

**Apple Music → iPod, on your Mac.** Browse albums in your local library, review what will change, and choose when to sync to your iPod.

**[Download Passage v8.3 for Mac](https://github.com/kirozeng/passage/releases/tag/app-2026-12-20-v83)** · Apple Silicon (arm64) · macOS 14+

Choose **Passage.dmg** under **Assets**. The app is ad-hoc signed and has not been notarized by Apple. Downloads, audio processing and stock iPod imports require [separate tools](#external-tools).

## Install

1. Open the DMG, drag **Passage** to **Applications**, then launch it from there.
2. If macOS blocks the first launch, check the SHA-256 on the release page. Only if you trust the build, go to **System Settings → Privacy & Security → Open Anyway** after the first attempt. On versions that offer it, you can also Control-click Passage and choose **Open**.

## Screenshots

![iPod library with album covers, device capacity and a prompt to review lossy tracks](docs/screenshots/passage-library-overview.jpg)

![Local albums grouped by artist alongside the connected iPod](docs/screenshots/passage-library-artist.jpg)

![Lossless Upgrade showing candidate matches and differences in track length](docs/screenshots/passage-lossless-upgrade.jpg)

## External tools

Install only the tools your workflow needs. The DMG does not bundle them, a data disk, account credentials or a subscription.

| Task | Manual setup |
| --- | --- |
| Download from Apple Music links | Configure [amdl](https://github.com/zhaarey/apple-music-downloader) and [wrapper-lite](https://github.com/SyngUp/wrapper/tree/lite) with your own authorized account. See the layout below. |
| Inspect or convert audio | Install [FFmpeg](https://ffmpeg.org/download.html) with both `ffprobe` and `ffmpeg` in `/opt/homebrew/bin` or `/usr/local/bin`. |
| Write to the stock iPod library | Install [podkit 0.6.0](https://github.com/jvgomg/podkit/releases/tag/podkit%400.6.0) as `/opt/homebrew/bin/podkit` or `/usr/local/bin/podkit`. Rockbox file transfers do not require podkit. |

### Apple Music downloads

Passage reads Apple Music song, album and playlist links. Follow the upstream setup guides and check that your installation provides the compatible macOS launchers and files shown below. Passage looks for them in `~/Library/Application Support/MusicBridge/`.

```text
amdl
libtemari.dylib
work/wrapper-lite-macos/
  start-local.sh
  login-local.sh
  qemu/data.img
```

The wrapper uses a local service on port `12340` and a valid ext4 data image. The app can create a starter `config.yaml` in its working directory (usually `~/MusicBridge/` for an installation in Applications). Complete the configuration locally using the downloader’s instructions. Keep credentials, tokens, login data and music files private.

## Try a small sync

1. Back up your iPod. Start with a few tracks in your local library.
2. Connect the iPod and check that the correct device is mounted and writable. Review the sync preview, including any tracks marked for conversion or skipping.
3. Confirm the import, eject safely, and check playback on the iPod. Connecting a device or finishing a download does not start an import.

Playback depends on the model, firmware and audio format. [Share your results or report a problem](https://github.com/kirozeng/passage/issues) with the iPod model, stock firmware or Rockbox version, macOS version and what happened during detection, import or playback. Omit serial numbers and account details.

## Build from source

Use macOS 14+, Swift 6+ and the macOS SDK. Run these commands from the repository root. The build does not require the external music tools.

```sh
swift build --package-path MacApp
bash script/check.sh
bash script/build_and_run.sh --build-only
bash script/package_dmg.sh
```

The scripts create `dist/Passage.app` and `dist/Passage.dmg` using the version in [VERSION](VERSION). For a local build, `bash script/install_native_engine.sh` downloads podkit 0.6.0 into the checkout’s `work/native-tools/` directory. It does not install podkit system-wide.

## Credits and license

Passage is an independent fork of [ZexinLiu725/music-bridge](https://github.com/ZexinLiu725/music-bridge). Thanks to the original author for the foundation. The source is available under the [MIT License](LICENSE), including the original copyright notice. Please direct Passage feedback to this repository.

Passage requests metadata and artwork from Apple Music. Only use music you have permission to access and follow the applicable service terms. Apple does not endorse this project. External tools, artwork and trademarks have separate terms. See [third-party notices](THIRD_PARTY_NOTICES.md) and [image credits](MacApp/Resources/CREDITS.md).
