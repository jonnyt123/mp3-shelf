# MP3 Shelf — Native iPhone App

**MP3 Shelf is a SwiftUI iOS app built in Xcode.** The repository contains one app, plus the media worker and development tooling that support it.

## Open the Xcode project

1. On a Mac, download this branch's ZIP or clone the repository.
2. Open **[ios/MP3Shelf.xcodeproj](ios/MP3Shelf.xcodeproj)** in Xcode.
3. Select the **MP3Shelf** scheme and an iPhone Simulator, then build/run.
4. For a real iPhone, configure Apple signing in Xcode. Use a clean Git checkout when running the signed acceptance helper. See **[ios/README.md](ios/README.md)** and **[ios/Install on iPhone.command](ios/Install%20on%20iPhone.command)**.

The app targets **iOS 17 or later** (as configured in the Xcode project). The existing macOS GitHub workflow selects **Xcode 16.4**. Native package dependencies are managed by Xcode/Swift Package Manager.

## What is included

- Offline local recording import, playback, playlists, search, shuffle and repeat.
- Spotify and Apple Music **playlist metadata** import, with independently resolved eligible recording sources and background transfers.
- Portable library archive import/export and native playback/data-integrity safeguards.
- SwiftUI player and library screens, bundled assets, focused Swift tests, and Mac verification scripts.

Spotify and Apple Music streams are not archived as third-party audio; the native app uses its own local recordings and permitted independent sources.

## Repository layout

```text
ios/
  MP3Shelf.xcodeproj/         Xcode project (open this)
  MP3Shelf/                   SwiftUI app, models, services, resources
  Tests/                      Native regression suites
  Packages/                   Local Swift packages
  scripts/                    Native QA and device utilities
  README.md                   Full native setup and verification
.github/workflows/
  ios-build.yml               Native Xcode verification
  mp3-shelf-delivery.yml      Native draft delivery
media-worker/                 Optional companion for approved media
```

## Verify locally

On a Mac with Xcode, use **`ios/Verify MP3 Shelf.command`** for the local release smoke check. The native project can also be built using:

```sh
xcodebuild -project ios/MP3Shelf.xcodeproj -scheme MP3Shelf \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

Other focused native checks and fixture-proof commands are documented in [ios/README.md](ios/README.md).

## Media worker and release verification

The app supports an optional media worker for approved inventory and authorized downloads. See [media-worker/README.md](media-worker/README.md) for its independent setup and verification. Node is used by native delivery tooling.

[Issue #6](https://github.com/jonnyt123/mp3-shelf/issues/6) tracks physical-iPhone acceptance. Simulator and unsigned builds verify compilation and simulator behavior.

The five scheduled development lanes submit to the existing integration inbox. Their current controller requires `main` to contain zero GitHub Actions workflows. Keep the candidate on its own branch until the promotion layout preserves that policy or the schedules adopt a verified replacement policy.
