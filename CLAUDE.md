# Wordlike (iOS)

**Before starting any work, always read these files:**
- `RULES.md` — Mandatory code quality rules. Follow them strictly.

## Project Structure
- **iOS app**: `Wordlike.swift` — SwiftUI app entry point
- **Shared code**: `Shared/` — Game logic, UI, environment keys, extensions
- **Resources**: `Resources/` — Localization files and word lists
- **Tests**: `WordlikeTests/` — Unit tests (XCTest)
- **Xcode project**: `SimpleWordGame.xcodeproj` (raw .xcodeproj, not generated)

## Build & Run
- `make setup` — Install pre-commit hooks and create config files from templates
- `make lint` — Run SwiftLint (strict mode)
- `make format` — Run SwiftFormat
- `make test` — Run unit tests

## Versioning
- Use `make bump-patch`, `make bump-minor`, or `make bump-major` to modify version numbers. Never edit `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION` in `project.pbxproj` by hand.
- Build numbers (`CURRENT_PROJECT_VERSION`) are set automatically by Xcode Cloud. Do not bump them manually.
- **Never push to `master` with a `MARKETING_VERSION` that is already released.** Every push to `master` makes Xcode Cloud archive and upload to TestFlight, and App Store Connect rejects builds for a version that is already approved or released (ITMS-90186 "train is closed", ITMS-90062). Before pushing, list the App Store versions (appstore skill, `/v1/apps/1619500618/appStoreVersions?fields[appStoreVersions]=versionString,appStoreState`):
  - If `MARKETING_VERSION` appears there in any state other than `PREPARE_FOR_SUBMISSION`, `REJECTED`, `METADATA_REJECTED` or `DEVELOPER_REJECTED`, bump it first (`make bump-patch` or `make bump-minor`).
  - `MARKETING_VERSION` must also be higher than every approved version.
- If an Xcode Cloud build fails at "Preparing build for App Store Connect", find the real cause (App Store Connect email, version states above) before doing anything else. The logs often show only a generic or misleading error. Never re-run a failed build unchanged unless the cause is confirmed to be transient.

## Conventions
- SwiftUI for all UI
- Follow SwiftLint and SwiftFormat rules (`.swiftlint.yml`, `.swiftformat`)
- Zero warnings allowed — fix all warnings immediately
- Full English, French, and Latvian localization coverage required
