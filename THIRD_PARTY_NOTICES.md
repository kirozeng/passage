# Third-party notices

This repository contains the Passage Swift and AppKit source, iPod import logic, build scripts, and project artwork. The source license is the MIT license in [LICENSE](LICENSE). That license does not automatically cover external programs, services, trademarks, reference images, or artwork.

## External tools and services

- [zhaarey/apple-music-downloader](https://github.com/zhaarey/apple-music-downloader) — an external amdl executable. This repository does not include its source, binary, configuration, media fixtures, or runtime data. Follow its upstream license and instructions.
- [WorldObservationLog/wrapper](https://github.com/WorldObservationLog/wrapper/tree/lite) — the external wrapper-lite service. It is installed and configured by the user. This repository does not include its source, binary, login state, or data disk.
- [podkit 0.6.0](https://github.com/jvgomg/podkit/tree/podkit%400.6.0) — an external process used by the stock iPod import path. The install script downloads it from the upstream Release into ignored work files. The project does not redistribute the binary. Bun, libgpod, and other bundled dependencies keep their own license obligations.
- [Apple Music](https://music.apple.com/) — public web and catalogue endpoints used for link resolution and catalog access. The project does not provide an Apple account or subscription.
- [TuneMyMusic](https://www.tunemymusic.com/) — an external migration link shown by the app. The user decides whether to visit it and must follow its terms.

## Reference data and image assets

- Device knowledge references [Apple model identification](https://support.apple.com/en-us/103823) and the [libgpod model table](https://github.com/gtkpod/libgpod/blob/main/src/itdb_device.c). These references are not copied into the repository.
- The default Classic 3G import target is a software configuration. The [Classic 3G specification](https://support.apple.com/kb/SP572?locale=en_US) confirms Apple Lossless support but does not establish a universal decoder limit for every file.
- ipod-classic-silver.png is credited to Michał Sulik under CC BY 3.0 in [MacApp/Resources/CREDITS.md](MacApp/Resources/CREDITS.md). The attribution records background removal and resizing.
- docs/screenshots/passage-library-overview.jpg, passage-library-artist.jpg, and passage-lossless-upgrade.jpg are JPEG exports of Mivo-cleaned product interface images based on screenshots supplied by the project owner and copied into this repository for the README on 2026-12-20. They are processed versions, not a separate authorization grant. Album artwork, fonts, trademarks, and other third-party elements visible inside the screenshots are listed factually and are not separately relicensed by this repository. Public use of the processed images still requires the project owner's confirmation. The supplied iPod screen images visibly retain the historical “MUSIC BRIDGE” label from the source interface.
- MusicBridgeArtwork.png and the derived icon files have no verifiable provenance or license record in this repository. Do not assume that the MIT source license covers them. Before public redistribution, obtain a written permission record from the asset owner, or replace/remove the assets and update the credits.
- Apple, iPod, Apple Music, and related product names and product imagery belong to their respective rights holders. This project is independent and has no Apple endorsement.

The project does not distribute music, lyrics, album covers downloaded from services, login credentials, cookies, subscription access, or a component archive. Users remain responsible for copyright, licensing, and service terms for content they access.
