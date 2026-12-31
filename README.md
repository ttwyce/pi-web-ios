# Pi Web for iOS

[简体中文](README.zh-CN.md)

This repository is an iOS port of [Pi Web for Android](https://github.com/agegr/pi-web-android) by [agegr](https://github.com/agegr), rebuilt for iPhone on iOS 16.0 or later (arm64). The original author and the original MIT licence are kept: see [LICENSE](LICENSE).

Opens [Pi Web](https://github.com/agegr/pi-web) at home from an iPhone, on any network. Scan a code once; no account, no VPN, no HTTPS setup.

**[Download the IPA](https://github.com/ttwyce/pi-web-ios/releases/latest/download/pi-web-ios.ipa)**

> **Early version.** It needs the newest desktop app of Pi Web with **Phone Access from Anywhere** ([agegr/pi-web#2361](https://github.com/agegr/pi-web/pull/2361)).

## Use

1. In Pi Web's menu on the Mac or Windows PC, choose **Connect a Phone…**.
2. In this app, choose **Scan Code**.

The app connects, signs in and shows Pi Web. The pages come from the computer, so updating Pi Web there is usually enough.

Scan another computer's code to add it. To switch, hold the app's icon, or go back from the page: each computer has a card with its page as last seen, kept on the phone only. There you open, remove and add computers. Each keeps its own sign-in, and the last three stay connected while the app is open, so switching back takes no time.

iOS suspends apps in the background, so coming back can take a moment to reconnect.

It needs iOS 16.0 or later on an arm64 iPhone.

## How it works

- [EasyTier](https://github.com/EasyTier/EasyTier) runs inside the app and connects the phone directly to the computer, encrypted. It uses no VPN slot.
- Pi Web appears at `http://127.0.0.1:<port>` on the phone, in a WKWebView.
- The code holds the network's key, a login code that works once, and which computer it is. The app checks the computer's own key before it sends anything, so another device with the network's key cannot take its place. The password never leaves the computer.
- Each computer has a WKWebView data store of its own (iOS 17 and later; iOS 16 shares one), since all of them are `127.0.0.1` here.
- When the computer goes away, the app reconnects by itself, shows how far it has come, and says when it is back.
- EasyTier has [one change](scripts/easytier.patch): a new connection looks for the computer twice a second at first instead of every five seconds, and asks again after one second when a question got lost.

Some pairs of networks allow no direct connection. The traffic then goes through a server that relays it and cannot read it, which is slower.

## Build

The [workflow](.github/workflows/ios.yml) builds the app on every push: EasyTier's iOS library (no TUN) with `scripts/easytier.patch`, the Xcode project from `ios/` with XcodeGen, then an unsigned IPA published to the `ios-latest` release.

The iOS port lives in `ios/`; the Android sources from the original repository are kept at the root as the base.

## License

[MIT](LICENSE). EasyTier is under the [LGPL v3](app/src/main/assets/licenses/EasyTier-LICENSE.txt), see [the notice](app/src/main/assets/licenses/NOTICE.txt).
