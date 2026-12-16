<div align="center">

<img src="assets/images/icon.png" alt="FlClash Guard" width="88">

# FlClash Guard

A macOS proxy client for inspecting AI app traffic and managing dedicated exit routes.

**[Download for Apple silicon](https://github.com/xw-Soleil/FlClash/releases)** · [Build from source](#build-from-source) · [简体中文](README_zh_CN.md)

</div>

## Install or upgrade

Guard currently ships for **Apple silicon Macs running macOS 12 or later**. The builds are not notarized by Apple.

1. Open [Guard Releases](https://github.com/xw-Soleil/FlClash/releases), choose a release and download the file ending in `-macos-arm64.dmg`. Compare its SHA-256 with the matching entry in the release’s `SHA256SUMS` file.
2. If upgrading, back up your profiles and settings, close apps using the proxy, then stop the proxy and quit the old client normally. Check that any system settings you changed have been restored.
3. Open the disk image, drag **FlClash Guard.app** to **Applications**, then launch it and check your active profile and AI exit.

**Upgrading from `0.9.5-guard.20261216.14` or earlier?** Install Guard manually once. Those builds still check the upstream project for updates. Guard keeps the existing `com.follow.clash` bundle identifier and data directory so you can reuse your profiles and preferences. Do not run both apps at the same time.

## Updates

Guard checks [xw-Soleil/FlClash](https://github.com/xw-Soleil/FlClash/releases) for its own releases. Choose **About → Update channel** to control what you receive.

- **Prerelease** includes previews and stable builds. Fresh installs of preview builds (`APP_ENV=pre`) default to this channel.
- **Stable** only offers stable builds. A newer preview alone will not trigger an update.

Upgrades keep your previous channel and automatic check settings. If you turned off **About → Auto check for updates**, turn it back on to resume automatic checks. You can also select **Check for updates** manually.

## AI Protection

- See which apps and domains are using each proxy. Test a dedicated exit or a two-hop route across subscriptions.
- Check DNS resolution, time zone and language settings. Review proposed changes and restore the settings Guard managed.
- If the main app quits unexpectedly while protection is active, a surviving core can briefly pause traffic it handles. This can affect other apps too.

**There is no system-wide kill switch.** Traffic outside the core or after the temporary pause ends may connect directly. If the app crashes, pause sensitive requests and verify the route before resuming.

## Build from source

On an Apple silicon Mac, install Xcode, Node.js with npm, [Flutter](https://docs.flutter.dev/get-started/install) 3.50.3, [Go](https://go.dev/dl/) 1.27 and [Rust](https://rustup.rs/). The [macOS workflow](.github/workflows/build-macos-fork.yaml) pins the CA bundle used by the core and the app.

```bash
git -c 'url.https://github.com/.insteadOf=git@github.com:' clone --recurse-submodules https://github.com/xw-Soleil/FlClash.git
cd FlClash
flutter pub get
bundle=core/Clash.Meta/component/ca/ca-certificates.crt
curl -fsSL --retry 3 https://curl.se/ca/cacert-2026-09-25.pem -o "$bundle" &&
  echo "a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505  $bundle" | shasum -a 256 -c - &&
  FLUTTER_MACOS_ARM64_ONLY=true dart tool/package.dart macos --arch arm64 --env pre
```

The build compiles the Go core and Rust libraries, installs `appdmg` through npm if needed and writes the packages to `dist/`. Run `dart tool/package.dart --help` for more options.

## Credits and license

FlClash Guard is an independently maintained fork of [FlClash](https://github.com/concord-net/FlClash), originally developed by chen08209 and contributors. It uses [mihomo (Clash.Meta)](https://github.com/MetaCubeX/mihomo). Guard retains the upstream [GPL-3.0 license](LICENSE).
