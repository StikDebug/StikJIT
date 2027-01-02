# StikJIT

<h3 align="center">
  <a href="https://discord.gg/ZnNcrRT3M8"><img src="https://img.shields.io/badge/Discord-join%20us-7289DA?logo=discord&logoColor=white&style=for-the-badge&labelColor=23272A" /></a>&nbsp;
  <a href="https://github.com/StikDebug/StikJIT/blob/main/LICENSE"><img src="https://img.shields.io/github/license/StikDebug/StikJIT?label=License&color=5865F2&style=for-the-badge&labelColor=23272A" /></a>&nbsp;
  <a href="https://github.com/StikDebug/StikJIT"><img src="https://img.shields.io/github/stars/StikDebug/StikJIT?label=Stars&color=FEE75C&style=for-the-badge&labelColor=23272A" /></a>&nbsp;
  <a href="https://github.com/StikDebug/StikJIT/releases"><img src="https://img.shields.io/github/v/release/StikDebug/StikJIT?label=Latest&color=00BFFF&style=for-the-badge&labelColor=23272A" /></a>&nbsp;
  <a href="https://deepwiki.com/StikDebug/StikJIT"><img src="https://img.shields.io/badge/Ask-DeepWiki-grey?style=for-the-badge&labelColor=23272A&color=007ec6" /></a>
</h3>

An iOS and tvOS XCFramework that enables JIT for another process over the device's RSD tunnel.

## Scope

StikJIT handles device preparation, tunnel creation, Developer Disk Image (DDI) downloading and mounting, debugger attachment, and JIT script execution for apps enabling JIT on the same device.

Pairing-file creation, import, storage, and placement are outside the library's scope. For pairing-file creation and placement, follow [StikDebug's pairing-file instructions](https://github.com/StikDebug/StikDebug/blob/main/PAIRING.md). The host app supplies StikJIT with the path to a readable pairing file.

## Integration

For iOS 26 JIT support, StikDebug URL integration, Built-in StikJIT setup, API usage, requirements, and recommended app settings, see [Integrating StikJIT](INTEGRATION.md).

## Shared source

Apps that embed the release XCFramework use `import StikJIT`. The framework includes the native idevice library and both JIT scripts. Linking StikCore separately would duplicate the native library.

[StikDebug](https://github.com/StikDebug/StikDebug) links the static `StikCore` product through Swift Package Manager. The framework and package share the Swift files in [StikCore](StikCore). Only the package includes [PackageSupport](PackageSupport).

StikDebug’s [build workflow](https://github.com/StikDebug/StikDebug/blob/main/.github/workflows/build_ipa.yml) selects the highest stable numeric StikJIT tag (for example, `2.0.2`) by default. Pushing the tag makes StikCore available to new builds immediately, even while the XCFramework is still building.

Shared Swift sources follow the repository’s MPL-2.0 license. Preserve the original idevice notices and the upstream terms on the native libraries.

## Build

Use Xcode 27.1 or later and XcodeGen to build the XCFramework for arm64 devices running iOS 17.4+ or tvOS 17.4+. Run these commands from the repository root.

```sh
xcodegen generate
xcodebuild archive \
  -project StikJIT.xcodeproj \
  -scheme StikJIT -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/StikJIT-iOS \
  SKIP_INSTALL=NO \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  CODE_SIGNING_ALLOWED=NO
xcodebuild archive \
  -project StikJIT.xcodeproj \
  -scheme StikJIT-tvOS -configuration Release \
  -destination 'generic/platform=tvOS' \
  -archivePath build/StikJIT-tvOS \
  SKIP_INSTALL=NO \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  CODE_SIGNING_ALLOWED=NO
xcodebuild -create-xcframework \
  -framework build/StikJIT-iOS.xcarchive/Products/Library/Frameworks/StikJIT.framework \
  -framework build/StikJIT-tvOS.xcarchive/Products/Library/Frameworks/StikJIT.framework \
  -output StikJIT.xcframework
```

## License

StikJIT is licensed under the MPL-2.0 (see [`LICENSE`](LICENSE)). It uses StikDebug as a reference.
