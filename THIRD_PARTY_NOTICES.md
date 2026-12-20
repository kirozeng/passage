# Third-party notices

Passage is independently maintained and based on [ZexinLiu725/music-bridge](https://github.com/ZexinLiu725/music-bridge). The [MIT License](LICENSE) retains the upstream copyright notice, © 2026 liuzexin725-maker. External software, services, media and trademarks remain subject to their own terms.

## External tools and services

The [setup guide](README.md) describes the tools to install separately. The Passage DMG does not include these tools or their runtime data.

- [amdl](https://github.com/zhaarey/apple-music-downloader) and [wrapper-lite](https://github.com/SyngUp/wrapper/tree/lite) provide the external download and local service components. Follow their upstream instructions and licenses. Passage does not supply a data disk, account or login state.
- [FFmpeg](https://ffmpeg.org/download.html) provides `ffprobe` for audio inspection and `ffmpeg` for conversion. Licensing depends on the build you install.
- [podkit 0.6.0](https://github.com/jvgomg/podkit/releases/tag/podkit%400.6.0) is the external tool for stock iPod imports. The optional [development install script](script/install_native_engine.sh) downloads the upstream binary into the local checkout. Bun, libgpod and other dependencies retain their own license obligations.
- [Apple Music](https://music.apple.com/) supplies catalog metadata and artwork. Users are responsible for their own access rights, subscription and compliance with service terms.

## Device references

Passage uses [Apple’s iPod identification guide](https://support.apple.com/en-us/103823) and the [libgpod model table](https://github.com/gtkpod/libgpod/blob/main/src/itdb_device.c) as references. The iPod classic (Late 2009) import profile is a software setting. Apple’s specification SP572 lists Apple Lossless support without establishing a universal limit for sample rate or bit depth. Confirm playback on the actual device.

## Artwork and trademarks

- [Image credits](MacApp/Resources/CREDITS.md) document Michał Sulik’s CC BY 3.0 iPod photograph, edits to the image, the README screenshots and the app icon. The source license grants no additional rights to third-party artwork. Confirm permission before reusing or redistributing these assets.
- Apple, Apple Music, iPod and related names and imagery belong to their respective rights holders. Passage is independent of Apple.
