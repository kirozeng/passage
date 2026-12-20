# Passage

[English](README.md) · **简体中文**

**Apple Music → iPod。** 在 Mac 上按专辑整理本地和 iPod 曲库。用「音质升级」（Lossless Upgrade）找出 iPod 里的有损曲目，匹配 Apple Music 上的无损版本。先预览变更，确认后再写入 iPod。

**[下载 Mac 版 Passage v8.3](https://github.com/kirozeng/passage/releases/tag/app-2026-12-20-v83)** · Apple Silicon（arm64）· macOS 14 及以上

在发布页的 **Assets** 下选择 **Passage.dmg**。[按用途查看所需工具](#外部工具)。

## 安装

1. 打开 DMG，将 **Passage** 拖到「应用程序」文件夹，从那里启动应用。
2. Passage 使用临时签名（ad-hoc），未经 Apple 公证。如果首次启动时被 macOS 拦截，可前往「系统设置 → 隐私与安全性」，点击「仍要打开」。部分系统版本也可以按住 Control 点按 Passage，选择「打开」。如需校验安装包完整性，可核对发布页提供的 SHA-256。

## 界面截图

![iPod 曲库中的专辑封面、设备容量和有损音轨检查入口](docs/screenshots/passage-library-overview.jpg)

![按歌手分组的本地专辑和已连接的 iPod](docs/screenshots/passage-library-artist.jpg)

![无损升级界面中的候选曲目与时长差异](docs/screenshots/passage-lossless-upgrade.jpg)

## 外部工具

只整理本地曲库或把音乐传到 Rockbox，不需要配置下载器或 `podkit`。以下工具按需安装，DMG 中只包含应用。

| 用途 | 手动配置 |
| --- | --- |
| 直接从 Apple Music 链接下载音乐 | 只有这一步需要 [amdl](https://github.com/zhaarey/apple-music-downloader) 和 [wrapper-lite](https://github.com/SyngUp/wrapper/tree/lite)。请使用自己的授权账号，按下方说明配置。 |
| 检查音频规格或转换音频 | 安装 [FFmpeg](https://ffmpeg.org/download.html)，确保 `/opt/homebrew/bin` 或 `/usr/local/bin` 下有 `ffprobe` 和 `ffmpeg`。 |
| 写入原厂 iPod 曲库 | 将 [podkit 0.6.0](https://github.com/jvgomg/podkit/releases/tag/podkit%400.6.0) 安装到 `/opt/homebrew/bin/podkit` 或 `/usr/local/bin/podkit`。 |

### Apple Music 下载

Passage 可读取 Apple Music 单曲、专辑和歌单链接。请按上游项目说明配置工具，并确认你的安装包含适配 macOS 的启动脚本和下列文件。Passage 在 `~/Library/Application Support/MusicBridge/` 下查找这些组件（沿用原项目目录名，兼容旧版配置）。

```text
amdl
libtemari.dylib
work/wrapper-lite-macos/
  start-local.sh
  login-local.sh
  qemu/data.img
```

wrapper 在本机使用 `12340` 端口，需要有效的 ext4 数据盘镜像。应用可在工作目录中生成初始 `config.yaml`。装到「应用程序」后，工作目录通常为 `~/MusicBridge/`（沿用原项目目录名以兼容旧数据）。请按下载器说明在本机补齐配置，不要公开凭据、令牌、登录数据或音乐文件。

## 第一次同步

1. 先备份 iPod，从本地曲库里选几首歌试用。
2. 连接 iPod，确认设备正确、已挂载且可写。查看同步预览，留意标记为转换或跳过的曲目。
3. 确认导入，完成后安全弹出 iPod，并在设备上试听。连接设备或完成下载都不会自动导入。

实际播放取决于机型、固件和音频格式。欢迎在 [Issues](https://github.com/kirozeng/passage/issues) 反馈 iPod 型号、原厂系统或 Rockbox 版本、macOS 版本，以及识别、导入、播放各步的结果。请隐去序列号和账号信息。

## 从源码构建

需要 macOS 14 及以上、Swift 6 及以上和 macOS SDK。在仓库根目录执行以下命令。构建应用本身无需安装上述音乐工具。

```sh
swift build --package-path MacApp
bash script/check.sh
bash script/build_and_run.sh --build-only
bash script/package_dmg.sh
```

脚本读取 [VERSION](VERSION) 中的版本号，生成 `dist/Passage.app` 和 `dist/Passage.dmg`。本地开发时，可运行 `bash script/install_native_engine.sh` 将 podkit 0.6.0 下载到当前仓库的 `work/native-tools/` 目录。该脚本不会全局安装 podkit。

## 致谢与许可

Passage 基于 [ZexinLiu725/music-bridge](https://github.com/ZexinLiu725/music-bridge) 独立开发和维护，感谢原作者的工作。源码采用 [MIT 许可证](LICENSE)，保留上游原始版权声明。Passage 的使用问题请在本仓库反馈。

Passage 向 Apple Music 请求元数据和封面。请只处理你有权使用的音乐，并遵守服务条款。本项目未获 Apple 背书。外部工具、图像与商标各有许可条件，详见[第三方声明](THIRD_PARTY_NOTICES.md)和[图片署名](MacApp/Resources/CREDITS.md)。
