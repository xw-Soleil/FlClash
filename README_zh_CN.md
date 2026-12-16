<div align="center">

<img src="assets/images/icon.png" alt="FlClash Guard" width="88">

# FlClash Guard

在 Mac 上查看 AI 应用走了哪条代理线路，管理专用出口和跨订阅双跳。

**[下载 Apple 芯片版](https://github.com/xw-Soleil/FlClash/releases)** · [从源码构建](#从源码构建) · [English](README.md)

</div>

## 安装与升级

Guard 目前为 **Apple 芯片 Mac** 发布安装包，需要 macOS 12 或更高版本。当前构建未经 Apple 公证。

1. 打开 [Guard 发布页](https://github.com/xw-Soleil/FlClash/releases)，选择版本，下载以 `-macos-arm64.dmg` 结尾的文件。安装前，将文件的 SHA-256 与同一版本 `SHA256SUMS` 文件中的对应条目核对。
2. 如果已经安装旧版，先备份订阅配置和设置，关闭正在使用代理的应用，再正常停止代理、退出旧版，并确认接管过的系统设置已还原。
3. 打开磁盘映像，将 **FlClash Guard.app** 拖入「应用程序」。启动后检查当前配置和 AI 出口。

**从 `0.9.5-guard.20261216.14` 或更早版本升级时，需要手动安装一次。** 这些旧版仍从上游项目检查更新。Guard 沿用原有应用标识 `com.follow.clash` 和数据目录，可以继续使用已有订阅和偏好设置。请勿同时运行两个版本。

## 更新设置

Guard 从 [xw-Soleil/FlClash](https://github.com/xw-Soleil/FlClash/releases) 检查和下载更新。打开「关于 → 更新渠道」选择要接收的版本。

- **预览版** 可接收预览版和正式版。首次安装预览构建（`APP_ENV=pre`）时默认使用此渠道。
- **正式版** 只接收正式发布的版本。只有新版预览包时，不会提示升级。

升级会保留之前选择的渠道和自动检查开关。如果曾关闭「关于 → 自动检查更新」，需重新打开开关才能恢复自动检查。也可以随时手动点击「检查更新」。

## AI 防护

- 查看应用和域名对应的代理线路，为 AI 专用出口或跨订阅双跳线路测速。
- 检查 DNS 解析、时区和语言，确认拟应用的更改，还原 Guard 接管的设置。
- 防护运行时如果主程序异常退出，仍在运行的内核可短暂暂停已接管的流量。其他应用的网络也可能暂时中断。

**系统级断网保护尚未实现。** 绕过内核的流量，或临时保护结束后的请求，仍可能直连。如遇闪退，请先暂停敏感请求，确认代理线路后再继续。

## 从源码构建

在 Apple 芯片 Mac 上准备 Xcode、Node.js 与 npm、[Flutter](https://docs.flutter.dev/get-started/install) 3.50.3、[Go](https://go.dev/dl/) 1.27 和 [Rust](https://rustup.rs/)。下方命令与 [macOS 构建流程](.github/workflows/build-macos-fork.yaml) 使用相同的 CA 证书包和校验值。

```bash
git -c 'url.https://github.com/.insteadOf=git@github.com:' clone --recurse-submodules https://github.com/xw-Soleil/FlClash.git
cd FlClash
flutter pub get
bundle=core/Clash.Meta/component/ca/ca-certificates.crt
curl -fsSL --retry 3 https://curl.se/ca/cacert-2026-09-25.pem -o "$bundle" &&
  echo "a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505  $bundle" | shasum -a 256 -c - &&
  FLUTTER_MACOS_ARM64_ONLY=true dart tool/package.dart macos --arch arm64 --env pre
```

构建时会编译 Go 内核和 Rust 库，缺少 `appdmg` 时会通过 npm 安装。安装包输出到 `dist/`。运行 `dart tool/package.dart --help` 可查看其他选项。

## 致谢与许可证

FlClash Guard 在 chen08209 与其他贡献者开发的 [FlClash](https://github.com/concord-net/FlClash) 基础上独立维护，采用 [mihomo（Clash.Meta）](https://github.com/MetaCubeX/mihomo) 内核，沿用上游的 [GPL-3.0 许可证](LICENSE)。
