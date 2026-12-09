# IPA-DLOSS

**IPA-DLOSS** (IPA Downloader Open-Source) is a clean-room, open-source SwiftUI iOS application for searching, purchasing free apps, downloading (including older versions via Version ID), sharing, and locally installing App Store `.ipa` packages using your own Apple ID — **no jailbreak required**.

Inspired by the open-source [`ipatool`](https://github.com/majd/ipatool) project and powered by MIT-licensed [`ApplePackage`](https://github.com/Lakr233/ApplePackage) (SAP v200 authentication & Store protocol), designed as a fully auditable, transparent alternative to closed-source iOS IPA downloaders.

---

## Features

- **100% Open-Source & Auditable (MIT License)** — Written in modern Swift 5.9 & SwiftUI (iOS 15.0+). All Apple Store requests go directly to Apple's official servers (`itunes.apple.com`, `init.itunes.apple.com`, `auth.tv.apple.com`, `buy.itunes.apple.com`).
- **Multi-Account Keychain Storage** — Sign in with multiple Apple IDs (with full Two-Factor Authentication support) stored securely in the iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Each account keeps isolated downloads.
- **Storefront Selection** — Switch between 140+ Apple App Store storefronts worldwide.
- **Flexible Search & History** — Search by app name, Bundle ID (`com.example.app`), or App Store URL (`apps.apple.com/.../id...`), with configurable result limits and automatic 15-item search history.
- **Version History & Specific Version IDs** — Browse available `softwareVersionExternalIdentifiers` or enter any specific external Version ID to download older app versions.
- **Automatic SINF & Metadata Injection** — Downloads apps via streaming `URLSessionDownloadTask` (supports >1 GB IPAs without high memory spikes) and injects `SC_Info` SINF signatures and `iTunesMetadata.plist` using `ZIPFoundation`.
- **Direct On-Device Local OTA Server & Share Sheet**:
  - Share/AirDrop `.ipa` files directly or open them in Files / AltStore / SideStore / TrollStore.
  - **Built-in Local OTA Server (`itms-services://`)** with **per-device generated TLS Root CA & Leaf Certificate** stored exclusively in your device's Keychain — **never** shipping a shared hardcoded Root CA private key in the repository or IPA.
- **Automated GitHub Actions CI/CD** — Generates the Xcode project with `XcodeGen`, runs XCTest unit tests on iOS Simulator, and builds an unsigned `IPA-DLOSS.ipa` ready for sideloading on every push or release tag.

> [!NOTE]
> **FairPlay DRM & Legal Notice**: IPA-DLOSS only downloads free applications or applications already owned by your Apple ID, and **preserves Apple's original FairPlay DRM and SINF signatures**. It does not crack, decrypt, or bypass DRM.

---

## Security & Architecture Highlights

| Area | Design Choice in IPA-DLOSS |
| :--- | :--- |
| **Apple ID Credentials** | Stored in iOS Keychain (`ThisDeviceOnly`), sent exclusively over HTTPS to Apple's endpoints. |
| **Local OTA TLS** | Generates a **unique 2048-bit RSA CA + leaf certificate per device** on-device using Apple's `Security.framework`, or lets you import your own `.p12`. Zero shared keys exist in this repository. |
| **ZIP / SINF Patching** | Uses pinned `ZIPFoundation 0.9.19` via Swift Package Manager. |
| **Build Reproducibility** | Declarative `project.yml` (`XcodeGen`) + GitHub Actions `macos-latest` workflow. |

---

## Building with GitHub Actions

This repository includes [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml):

1. Push this repository to GitHub (e.g., `https://github.com/<your-username>/IPA-DLOSS`).
2. Go to the **Actions** tab → select **Build IPA-DLOSS** → run manually (`workflow_dispatch`) or push a commit to `main`.
3. Download **`IPA-DLOSS.ipa`** from the workflow run's **Artifacts** section.
4. Pushing a Git tag matching `v*` (e.g. `git tag v1.0.0 && git push --tags`) automatically creates a GitHub Release with `IPA-DLOSS.ipa` and `SHA256SUMS.txt` attached.

### Local Build (macOS + Xcode 15/16)

```bash
brew install xcodegen
xcodegen generate
xcodebuild build \
  -project IPA-DLOSS.xcodeproj \
  -scheme IPA-DLOSS \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""
```

---

## Installing `IPA-DLOSS.ipa` on iOS

Because GitHub Actions builds an unsigned `.ipa`, sign and install it using any standard sideloading tool:
- **AltStore / SideStore**: Open the `.ipa` directly from Files or AirDrop.
- **Sideloadly**: Drag `IPA-DLOSS.ipa` onto Sideloadly with your iOS device connected.
- **TrollStore** *(iOS 14.0–17.0 supported devices)*: Open `IPA-DLOSS.ipa` in TrollStore directly.

---

## Local OTA Installation Setup (Optional)

If you prefer installing downloaded apps directly from inside IPA-DLOSS instead of sharing via AirDrop:

1. Open **Settings → Local OTA Install Setup**.
2. Tap **Generate Per-Device Certificate** to create a unique RSA CA + TLS identity stored only in your device's Keychain.
3. Tap **Install CA Profile** — Safari opens the local profile endpoint (`http://127.0.0.1:<port>/ca.mobileconfig`).
4. In iOS **Settings → General → VPN & Device Management**, install the **IPA-DLOSS Local CA** profile.
5. In iOS **Settings → General → About → Certificate Trust Settings**, enable full trust for **IPA-DLOSS Local CA**.
6. Go to **Downloads**, tap any `.ipa`, and select **Install Directly (Local OTA)**.

> **Recommendation**: Apple's `itms-services://` OTA installs may occasionally omit automatic App Store updates. For the cleanest installation experience, sharing the `.ipa` via **AirDrop** from another Apple device requires no local CA profile at all.

---

## Project Structure

```text
IPA-DLOSS/
├── .github/workflows/build-ipa.yml   # CI/CD: XcodeGen + XCTest + unsigned .ipa build
├── project.yml                       # Declarative XcodeGen specification
├── Resources/                        # Info.plist, Assets, en/vi localizations
├── Sources/
│   ├── App/                          # SwiftUI entry point & shared AppState
│   ├── StoreCore/                    # Apple Bag, Auth, Search, Purchase & Download API
│   ├── SecurityCore/                 # Keychain account vault & device GUID manager
│   ├── DownloadCore/                 # Streaming downloader & SINF/iTunesMetadata patcher
│   ├── InstallCore/                  # ASN.1 DER X.509 generator, NWListener OTA server, Share
│   └── UI/                           # Search, Downloads, Accounts, Settings SwiftUI views
└── Tests/IPA-DLOSSTests/             # Unit tests for parsers, SINF patching, DER/TLS & manifests
```

---

## License

Released under the [MIT License](LICENSE).
