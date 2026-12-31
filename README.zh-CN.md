# Pi Web iOS 版

[English](README.md)

本仓库是 [Pi Web 安卓版](https://github.com/agegr/pi-web-android)（原作者 [agegr](https://github.com/agegr)）的 iOS 移植版，支持 iOS 16.0 及以上的 arm64 iPhone。保留原作者及原 MIT 许可证，见 [LICENSE](LICENSE)。

在任何网络下，用 iPhone 打开家里的 [Pi Web](https://github.com/agegr/pi-web)。扫一次码就行，不用注册账号、不占用 VPN，也不用配置 HTTPS。

**[下载 IPA](https://github.com/ttwyce/pi-web-ios/releases/latest/download/pi-web-ios.ipa)**

> **早期版本。** 需要带有**手机远程访问**的最新 Pi Web 桌面版（[agegr/pi-web#2361](https://github.com/agegr/pi-web/pull/2361)）。

## 使用

1. 在 Mac 或 Windows 电脑上，打开 Pi Web 的菜单，选择**连接手机…**。
2. 在这个应用里选择**扫描二维码**。

应用会自动连接、登录并显示 Pi Web。界面来自电脑，所以平时只需要更新电脑上的 Pi Web。

扫描另一台电脑的二维码就能添加它。要切换时，长按应用图标，或者从页面一直返回，就会看到电脑列表，可以打开、删除或添加电脑。每台是一张卡片，显示上次离开时的画面，这张图只存在手机上。每台的登录状态分开保存；应用打开时，最近用过的三台会保持连接，切换回去不用等。

iOS 会挂起后台应用，切回来时可能要等一下重连。

需要 iOS 16.0 或以上的 arm64 iPhone。

## 工作方式

- 应用内置 [EasyTier](https://github.com/EasyTier/EasyTier)，让手机和电脑直接连接并加密。它不占用 VPN。
- Pi Web 出现在手机自己的 `http://127.0.0.1:<端口>`，由应用里的 WKWebView 显示。
- 二维码里有内网密钥、一个只能用一次的登录码，以及电脑的身份信息。应用会先核对电脑自己的密钥，再发送任何内容，所以别的设备拿到内网密钥也不能冒充它。密码不会离开电脑。
- 每台电脑在手机上都是 `127.0.0.1`，所以各用一个独立的 WKWebView 数据存储（iOS 17 及以上；iOS 16 共用一份）。
- 电脑断开时，应用会自动重连，并显示进行到哪一步，连上后也会提示。
- EasyTier 有[一处改动](scripts/easytier.patch)：新连接在开始时每半秒找一次电脑，而不是每五秒一次；询问丢失时，一秒后就重问。

有些网络之间无法直接连接，这时流量会经过服务器中转，服务器看不到内容，但速度较慢。

## 构建

每次推送时，[工作流](.github/workflows/ios.yml) 会构建应用：用 `scripts/easytier.patch` 编译 EasyTier 的 iOS 库（无 TUN），用 XcodeGen 从 `ios/` 生成 Xcode 工程，再把未签名的 IPA 发布到 `ios-latest` release。

iOS 移植代码在 `ios/`；仓库根目录保留了原安卓项目的源码作为基础。

## 许可证

[MIT](LICENSE)。EasyTier 使用 [LGPL v3](app/src/main/assets/licenses/EasyTier-LICENSE.txt)，见[说明](app/src/main/assets/licenses/NOTICE.txt)。
