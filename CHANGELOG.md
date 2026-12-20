# 更新日志 / Changelog

## [Passage v8.3](https://github.com/kirozeng/passage/releases/tag/app-2026-12-20-v83) — 2026-12-20

- 发布 Apple Silicon 版 `Passage.dmg`，适用于 macOS 14 及以上。应用采用临时签名（ad-hoc），未经 Apple 公证，外部工具需按用途另行安装。详见[安装说明](README.zh-CN.md)。
- Published `Passage.dmg` for Apple Silicon Macs running macOS 14 or later. The app is ad-hoc signed and has not been notarized by Apple. See the [setup guide](README.md) for required external tools.

## 历史记录 / Earlier changes

### 8.3 — 2026-12-05

#### 修复 / Fixed
- 登录成功后状态不变绿：在登录窗口里输完账号密码、日志已经写了登录成功，回到软件却还显示没登录，必须手动点一次「检查状态」才行（已收到 4 例）。原因是登录完成后软件只反复探测下载服务、却没人把服务启动起来。现在登录后会自动把服务拉起来并持续检测（最长约 15 分钟，覆盖输密码和等验证码的时间），登录一落地状态就自动变绿，不用再点。
  Fixed the status light never turning green after a successful Apple login (4 reports): the post-login poll only probed the download service but never started it. The poll now starts the service once the login VM exits and keeps watching for about 15 minutes, so the status turns green on its own.

### 文档 / Documentation — 2026-11-06

- 新增英文版 README.en.md，README 顶部加中英切换链接（提交 `deca6bd`、`15ba889`）
  Added README.en.md with a language switcher at the top of both READMEs

### SwiftUI v4.3 — 2026-11-05

版本 / Version: SwiftUI v4.3（bundle id `cn.unmeta.musicbridge.rebuilt`），提交 / commit `c199aa4`

#### 变更 / Changed
- 下载默认音质改为 Apple Lossless 无损档并封顶 48 kHz（`alac-max` = 48000），不再默认下 Hi-Res 高采样率，减少导入前的转换需求
  Default download quality is now Apple Lossless capped at 48 kHz to reduce conversions during import
- 下载改为整单平铺：一张歌单的歌直接平铺进以歌单命名的单个文件夹，不再按歌手、专辑拆子文件夹（amdl 新增 `--save-subfolder`）
  Downloads are now flat: a whole playlist lands in a single folder named after the playlist, with no per-artist or per-album subfolders
- 导入改为单层结构：导入 iPod 时只建一层以歌单命名的文件夹，歌曲按歌单顺序编号平铺，同名 jpg 封面一并导入
  Imports are now single-level: one folder named after the playlist, tracks flat inside numbered in playlist order, same-name jpg covers included

#### 修复 / Fixed
- 修复导入时把歌曲套进多层嵌套副本目录的问题（歌单名/歌单 ID/UUID/逐首编号文件夹），现为单层歌单文件夹
  Fixed imports nesting tracks inside multi-level generated folders; they now land in a single playlist folder

#### 说明 / Notes
- 音源机制：以 Apple Music 链接为下载入口，音频在本地解密后再按确认导入 iPod
  How it works: Apple Music links are the download entry point; audio is decrypted locally and imported to the iPod only after confirmation
- 文档补齐：界面口径统一为 SwiftUI，补平铺下载与单层导入的行为说明，与 Rockbox 固件仓库互链（提交 `423ea4b`）

### 首次公开源码 / Initial source release — 2026-10-08

- 首次公开源码（source beta，提交 `bf246c2`）
  First public source release
