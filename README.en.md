# Passage

<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>

A native macOS tool for the Apple Music → iPod workflow, with a local library and explicit device imports.

## Screenshots

![Passage library overview](docs/screenshots/passage-library-overview.jpg)
![Passage artist library](docs/screenshots/passage-library-artist.jpg)
![Passage lossless upgrade](docs/screenshots/passage-lossless-upgrade.jpg)

> **Fork and source status**
>
> This repository is developed from [ZexinLiu725/music-bridge](https://github.com/ZexinLiu725/music-bridge). It is an independent fork and is not the original author's official release or support channel. The original MIT license, copyright notice, and third-party terms remain in [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
>
> This is a source-only beta. This repository currently has no GitHub Release, tag, prebuilt app, component archive, or data-disk asset. Older component archives, data-disk files, and app ZIP links are not valid installation instructions.

## What the app does

- Reads public Apple Music song, album, and playlist links.
- Uses the Apple Music connection to download into the local library, then imports to an iPod only after confirmation.
- Runs your separately installed amdl downloader and wrapper-lite service on your Mac.
- Copies downloaded files to a mounted, writable iPod only after you confirm an import.
- Supports Rockbox and the stock iPod music library. Device detection does not claim that a device has been tested for playback.
- Preserves playlist order, tags, embedded artwork, and safety backups where the selected import path supports them.

The full download chain and physical-device workflows still depend on external services, an Apple account, and hardware-specific behaviour. Start with a small playlist and a device backup.

## Build from a clean clone

Building the app does not require the external download tools.

Requirements are macOS 14 or newer, Swift 6 or newer, and the macOS SDK. The verified development machine is Apple Silicon on macOS 27.2. Other systems have not been tested.

    swift build --package-path MacApp
    bash script/check.sh
    bash script/build_and_run.sh --verify
    bash script/package_dmg.sh

script/build_and_run.sh creates dist/Passage.app. script/package_dmg.sh rebuilds the app, verifies its ad-hoc signature, and creates dist/Passage.dmg with Passage.app and an Applications shortcut. The bundle version comes from the tracked root VERSION file. If an older checkout is missing that file, the build script uses the reproducible development version 0.0.0-dev and prints a warning. The app and DMG are ad-hoc signed and not notarized. The first launch may require right-clicking Passage and choosing Open, or allowing it in System Settings. No installer or prebuilt download is published here.

## Configure external download tools

The source distribution does not ship a downloader, wrapper, login state, configuration, or data disk. Automatic component installation is disabled because this repository has no published, verifiable component asset.

Install and license these projects separately by following their own documentation.

- [amdl](https://github.com/zhaarey/apple-music-downloader)
- [wrapper-lite](https://github.com/WorldObservationLog/wrapper/tree/lite)

The app uses the following local layout under the MusicBridge directory in your Application Support folder.

    amdl
    libtemari.dylib
    work/wrapper-lite-macos/

The wrapper directory must contain the launcher and login files supplied by wrapper-lite. Its qemu/data.img must be a valid ext4 image. A legacy layout with amdl and work/wrapper-lite-macos in the project root is copied into Application Support on first launch, and the originals are left untouched.

config.yaml stays in the project or selected music-library directory and is never part of this repository. The app may create a placeholder with fields such as media-user-token and authorization-token. Replace those placeholders with values obtained through the downloader's own setup. Never commit the file, login state, cookies, tokens, or downloaded music.

The wrapper service listens on http://127.0.0.1:12340. ffprobe from FFmpeg is needed for audio inspection. The app does not store Apple passwords. Login happens inside the external tools on your machine.

## Import to an iPod

1. Back up the iPod and mount it as a writable volume.
2. Download or place a small set of audio files in the configured local library.
3. Connect the iPod and wait for the app to identify a supported volume.
4. Review the preview, then explicitly confirm the import.
5. Safely eject the iPod and verify playback on the device.

The app does not import automatically when a download completes or when a device appears. Files with the same path and size may be reused. Equal size is not a content identity check. Device writes are not a substitute for a backup.

The stock import path uses [podkit 0.6.0](https://github.com/jvgomg/podkit/tree/podkit%400.6.0), installed separately with bash script/install_native_engine.sh. That script downloads from the upstream podkit Release into ignored work files. It does not modify an iPod during installation.

## Updates and releases

The app only checks releases from kirozeng/passage. It ignores component-pack tags and shows no banner when the repository has no published app release. The current repository has no Release or tag, so source builds and manual dependencies are the supported distribution form.

## Third-party resources and artwork

External tools, services, the CC BY iPod reference image, the user-provided product interface screenshots, Apple and iPod trademarks, and project artwork are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [MacApp/Resources/CREDITS.md](MacApp/Resources/CREDITS.md).

The three README screenshots are Mivo-cleaned versions based on screenshots supplied by the project owner, exported as JPEG files for this repository. Album artwork, fonts, trademarks, and other third-party elements visible inside the screenshots are not separately relicensed or presented as independently authorized by this repository. Public use of the processed images still requires the project owner's confirmation.

## Privacy and legal use

Playlist metadata and artwork are requested from Apple Music endpoints. Audio downloads and login state remain in your locally configured tools. The project does not provide a subscription, an account, a downloader binary, or authorization to access music.

Only process music that you are allowed to access. Apple, iPod, Apple Music, and other product names belong to their respective rights holders. This project is not affiliated with or endorsed by Apple or the upstream repository author.

## License

The source in this repository is distributed under the [MIT License](LICENSE), including the original copyright notice preserved from the upstream project. External dependencies, services, trademarks, and assets remain subject to their own terms. See the third-party notices before redistributing a build.
