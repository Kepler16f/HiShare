# hAshare

在 **Android 和 Windows ARM64** 之间通过局域网互传文件。两端可以直接收发，无需注册账号或上传到云盘。手机可以从系统分享面板发送，电脑可以把文件或整个文件夹拖到浮窗上。

本项目由 Kepler16f 基于 LCH 的 [HiShare](https://github.com/SoulLinkIly/HiShare) 移植和扩展。Windows 端与 Android 端共用 Rust 传输核心，也可与支持「华为分享」的鸿蒙设备、安装「鸿蒙星河互联」的 iPad 互传。具体兼容性取决于设备和系统版本，iPhone 尚未验证。

## 下载安装

[查看 v0.1.3 发布说明](https://github.com/Kepler16f/HiShare/releases/tag/v0.1.3) · [全部版本](https://github.com/Kepler16f/HiShare/releases)

大多数安卓手机和平板请选择 **Android ARM64**。电脑请先在 Windows「设置 → 系统 → 系统信息」查看处理器架构。

| 设备 | 下载 v0.1.3 |
| --- | --- |
| Windows ARM64 电脑 | [安装程序 · EXE](https://github.com/Kepler16f/HiShare/releases/download/v0.1.3/hAshare-0.1.3-windows-arm64-setup.exe) |
| Android ARM64 · arm64-v8a | [ARM64 APK](https://github.com/Kepler16f/HiShare/releases/download/v0.1.3/hAshare-0.1.3-25-arm64.apk) |
| Android ARM32 · armeabi-v7a | [ARMv7 APK](https://github.com/Kepler16f/HiShare/releases/download/v0.1.3/hAshare-0.1.3-25-armv7.apk) |
| Android x86 64 位 | [x86_64 APK](https://github.com/Kepler16f/HiShare/releases/download/v0.1.3/hAshare-0.1.3-25-x86_64.apk) |
| Android x86 32 位 | [x86 APK](https://github.com/Kepler16f/HiShare/releases/download/v0.1.3/hAshare-0.1.3-25-x86.apk) |

Android 要求 8.0 及以上。四个 APK 均为构建 25。32 位 x86 使用 Flutter JIT Release 引擎，调试功能已关闭，尚未在该架构的设备上实测。Windows x64 用户可查看[上游项目](https://github.com/SoulLinkIly/HiShare)。

> **本地测试进度**　Android ARM64 已构建 0.1.3+26，调整了从桌面、通知和分享面板打开应用时的任务复用逻辑，以解决最近任务中出现多张 hAshare 卡片的问题。尚待真机验证，此改动未包含在上方下载包中。

## 第一次互传

1. **连接网络。** 让手机和电脑接入同一个允许设备互访的局域网。电脑可以接网线，手机连接同一路由器的 Wi-Fi。
2. **启动两端。** 在 Windows 上安装并运行程序，在系统托盘找到图标，允许应用在当前可信网络中通信。首次打开 Android 端时，建议允许通知，方便在后台确认来件。
3. **选择文件和目标设备。** 从下面任选一个方向试发小文件。接收端出现确认请求时，核对发送设备和文件名后再接收。

### 手机发到电脑

在相册或文件管理器中选中一个或多个文件，点「分享 → hAshare」。等文件暂存完成、出现在待发送列表后，选择电脑发送。也可以直接在 hAshare 内选文件。

### 电脑发到手机

将文件或文件夹拖到 Windows 浮窗，选择目标手机。传输完成后，手机在前台会显示应用内提示，在后台会显示系统通知。

- 点 **「打开保存位置」** 会尝试在文件管理器中定位接收目录。系统不支持时会回退到文件选择器。
- 点 **通知正文** 会进入系统文件选择器，初始位置指向接收目录。
- 在「设置 → 文件保存位置」更改接收目录。在同一页可关闭默认开启的「接收后显示保存位置入口」。

## 后台互传与网络排查

**手机退到后台后怎么接收？** 在 Android 控制中心编辑快捷开关，添加 hAshare。开启后，互传服务可在后台运行。若遇到锁屏后离线，请检查系统是否限制了 hAshare 的后台运行或电池使用。

**设备列表里找不到对方？** 先确认两端的互传服务已开启。检查 Windows 防火墙是否允许应用在当前网络通信。默认使用 UDP 5684 发现设备、TCP 5684 传输文件。访客 Wi-Fi 或开启了客户端隔离的网络可能禁止设备互访。

**校园网里两端不在同一网段？** 如果设备之间可以直接访问，但广播发现不到对方，可在 Android 设置中打开「校园网跨网段支持」，添加对端的局域网 IP 进行单播探测。此功能无法绕过网络隔离。

**开着 VPN 时传输中断？** Windows 端优先使用 Wi-Fi 或以太网。若仍提示网络连接更改，请检查 VPN 是否允许访问局域网，并避免在传输时切换网络。当前不支持断点续传，中断后需重新发送。

## 源码与文档

| 入口 | 内容 |
| --- | --- |
| [Android 应用](android-hashare/) | Flutter 界面、Kotlin 系统分享、通知与后台服务 |
| [Android Rust 核心](android-hashare/rust_core/) | 通过 FFI 向应用提供设备发现和文件传输能力 |
| [Windows 源码](src/) · [构建脚本](src/build.ps1) · [安装脚本](installer/HiShare-ARM64.iss) | Rust 桌面端、命令行工具与 Inno Setup 打包配置 |
| [x86 引擎工作流](.github/workflows/android-x86.yml) | 在 Linux 上构建 32 位 x86 JIT Release 引擎及配套文件。APK 组装和签名在本地完成 |
| [使用说明](使用说明.md) · [版本说明](版本说明.md) | 上游 HiShare 1.8.6 的 Windows 操作说明和历史测试记录。当前分支的安装包与更新内容以 Releases 为准 |

反馈问题时，请附上两端的设备型号、系统版本、应用版本和构建号，以及发送方向、操作步骤和完整错误提示。后台问题请注明是按 Home 键、划掉最近任务，还是在系统设置中强行停止了应用。

## 许可与声明

本项目沿用上游 [PolyForm Noncommercial 1.0.0](LICENSE) 许可。个人非商业使用免费，商业使用需另行取得授权。详见 [许可与声明](NOTICE.md) 和 [Android 上游声明](android-hashare/NOTICE_UPSTREAM.md)。

本项目为第三方互操作实现，与华为、苹果等厂商无隶属、合作或背书关系。相关商标归各自权利人所有。
