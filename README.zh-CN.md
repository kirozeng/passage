# Passage

<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong></p>

面向 Apple Music → iPod 流程的原生 macOS 工具，支持本地曲库整理与明确确认后的 iPod 导入。

## 界面截图

![Passage 曲库总览](docs/screenshots/passage-library-overview.jpg)
![Passage 艺术家曲库](docs/screenshots/passage-library-artist.jpg)
![Passage 无损升级](docs/screenshots/passage-lossless-upgrade.jpg)

> **Fork 与源码状态**
>
> 本仓库基于 [ZexinLiu725/music-bridge](https://github.com/ZexinLiu725/music-bridge) 开发，是独立维护的 fork，不是原作者的官方发行版或支持渠道。原项目的 MIT 许可证、版权声明和第三方条款保留在 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 中。
>
> 当前是源码测试版。本仓库目前没有 GitHub Release、Tag、预构建 App、组件压缩包或 data-disk 资产。旧文档里的组件包、data-disk 和旧 App 压缩包地址都不能作为安装说明。

## 功能

- 读取 Apple Music 的公开单曲、专辑和歌单链接。
- 通过 Apple Music 连接下载到本地曲库，再按你的确认导入 iPod。
- 调用你在本机单独安装的 amdl 下载器和 wrapper-lite 服务。
- 只有在你确认后，才把下载文件复制到已挂载且可写的 iPod。
- 支持 Rockbox 和原生 iPod 音乐库。设备识别不等于已经验证过每台设备的实际播放。
- 在对应导入路径支持的范围内保留歌单顺序、标签、内嵌封面和安全备份。

完整下载链路和实体设备流程依赖外部服务、Apple 账号及具体硬件行为。第一次使用请先选少量歌曲，并提前备份设备。

## 从干净克隆构建

构建 App 不需要外部下载工具。

需要 macOS 14 或更新版本、Swift 6 或更新版本以及 macOS SDK。已验证环境为 Apple Silicon 与 macOS 27.2，其他系统尚未测试。

    swift build --package-path MacApp
    bash script/check.sh
    bash script/build_and_run.sh --verify
    bash script/package_dmg.sh

script/build_and_run.sh 会创建 dist/Passage.app。script/package_dmg.sh 会重新构建 App、核对临时签名，并生成包含 Passage.app 和 Applications 快捷方式的 dist/Passage.dmg。Bundle 版本来自仓库根目录、应纳入版本控制的 VERSION 文件。旧克隆缺少该文件时，构建脚本使用可复现的开发版本 0.0.0-dev 并打印警告。App 和 DMG 都使用临时 ad-hoc 签名，未公证。首次打开可能需要右键点击 Passage 选择“打开”，或在系统设置中放行。本仓库目前没有已发布的安装包或预构建下载。

## 配置外部下载工具

源码分发不包含下载器、wrapper、登录状态、配置文件或数据盘。由于本仓库没有已发布且可验证的组件资产，自动安装组件功能已关闭。

请按各自项目的说明单独安装并遵守其许可证。

- [amdl](https://github.com/zhaarey/apple-music-downloader)
- [wrapper-lite](https://github.com/WorldObservationLog/wrapper/tree/lite)

App 使用 Application Support 下的 MusicBridge 目录保存手动安装的组件。

    amdl
    libtemari.dylib
    work/wrapper-lite-macos/

wrapper 目录需要包含 wrapper-lite 提供的启动与登录文件，qemu/data.img 需要是真正的 ext4 镜像。旧版本把 amdl 和 work/wrapper-lite-macos 放在项目根目录时，首次启动会复制到 Application Support，原文件不会删除。

config.yaml 留在项目或选定的音乐库目录中，不属于仓库内容。App 可能自动生成带有 media-user-token、authorization-token 等字段的占位配置，请按下载器项目的方式替换为你自己的值。不要提交配置、登录状态、Cookie、令牌或下载音乐。

wrapper 服务监听 http://127.0.0.1:12340。音频检查需要 FFmpeg 提供的 ffprobe。Apple 密码只在外部工具的本机登录流程中输入，App 不保存密码。

## 导入 iPod

1. 先备份 iPod，并以可写卷挂载。
2. 在本地音乐库放入少量下载好的音频。
3. 连接 iPod，等待 App 识别受支持的设备卷。
4. 检查预览，明确确认后再导入。
5. 安全弹出 iPod，并在设备上验证播放。

下载完成或设备出现时都不会自动导入。相同路径且大小相同的文件可能复用，大小相同不代表内容相同。设备写入不能替代备份。

原生导入路径使用 [podkit 0.6.0](https://github.com/jvgomg/podkit/tree/podkit%400.6.0)，可用 bash script/install_native_engine.sh 单独安装。该脚本从 podkit 上游 Release 下载文件到被忽略的 work 目录，安装过程不会修改 iPod。

## 更新与发布

App 只检查 kirozeng/passage 自己的 Release，并忽略组件包 Tag。仓库没有 App Release 时不会显示更新提示。当前仓库没有 Release 或 Tag，因此源码构建与手动配置外部依赖是唯一诚实可用的分发形态。

## 第三方资源与图标素材

外部工具、服务、CC BY iPod 参考图、用户提供的产品界面截图、Apple 与 iPod 商标以及项目图标素材，记录在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [MacApp/Resources/CREDITS.md](MacApp/Resources/CREDITS.md) 中。

三张 README 截图是基于项目所有者提供的截图、经 Mivo 清理后导出为 JPEG 的版本。截图中可见的专辑封面、字体、商标和其他第三方元素没有在本仓库中单独重新授权，也不被表述为已获得本仓库的独立授权。处理后图片的公开使用仍需项目所有者确认。

## 隐私与合法使用

歌单元数据和封面会请求 Apple Music 的接口。音频下载与登录状态留在你配置的本地工具中。本项目不提供订阅、账号、下载器二进制或访问音乐的授权。

只处理你有权访问的音乐。Apple、iPod、Apple Music 和其他产品名称属于各自权利人。本项目与 Apple 或原作者没有关联，也没有获得其背书。

## 许可证

本仓库源码采用 [MIT License](LICENSE)，并保留上游项目原有的版权声明。外部依赖、服务、商标和素材遵守各自条款。重新分发构建产物前请阅读第三方声明。
