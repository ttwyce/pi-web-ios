# Pi Web for iOS

Unofficial iOS port of [agegr/pi-web-android](https://github.com/agegr/pi-web-android) (MIT, 0.9.0 / ec78e3e).

Opens Pi Web (on your Mac / Windows PC) from an iPhone on any network: scan the computer's code once, EasyTier embeds in the app (no TUN, no VPN slot) and Pi Web appears at http://127.0.0.1:<port> in a WKWebView.

- Minimum iOS 16.0, arm64.
- Built as an **unsigned / ad-hoc signed IPA** (no Apple Developer account, no Apple signing certificate). Install method is up to the user (jailbreak / TrollStore / AppSync / re-sign).
- iOS port lives in `ios/`. The upstream Android project is imported into the repository root on the first CI run as the base (app/, gradle/, scripts/, ...).

## Build

The GitHub Actions workflow `.github/workflows/ios.yml` runs on every push to `main` (macOS runner, free for public repos):

1. imports `agegr/pi-web-android` @ ec78e3e (first run only)
2. builds EasyTier v2.7.2 `easytier-ios` static library (no TUN C ABI) with `scripts/easytier.patch`
3. generates the Xcode project with XcodeGen and builds with `CODE_SIGNING_ALLOWED=NO`
4. ad-hoc signs (`codesign -s -`, not an Apple identity), zips `Payload/PiWeb.app` into `pi-web-ios.ipa`
5. publishes it to the rolling GitHub Release `ios-latest`

## Differences from Android

- No background keep-alive: iOS suspends the app in background; the tunnel reconnects when the app returns to foreground.
- Per-computer WebView profiles use `WKWebsiteDataStore(forIdentifier:)` on iOS 17+; on iOS 16 all computers share the default cookie store (same fallback the Android app has for old WebViews).
- TLS gate pinning is identical: pin = base64url(SHA256(SPKI DER)[0..16]), ALPN `pi-web`.
- Notification shim injected at document start via `WKUserScript` + `WKScriptMessageHandler`, shown with local `UNUserNotificationCenter` notifications.

## Licence

MIT for this port (see LICENSE, original copyright agegr); EasyTier is LGPL-3.0 (see Licenses/NOTICE.txt).
