# CullKit

An iPhone app that declutters the photo library by **topic group** instead of photo by photo.
It bundles photos into groups ("Rocket launches", "Video games", "Receipts"), suggests one
action per group with a reason, and lets you decide for the whole group:

- **Discard** — iOS asks for confirmation; photos go to Recently Deleted for 30 days.
- **Keep** — never suggested again.
- **Notes** — drafts a note from the group, which you share to Apple Notes, Notion or any
  other app, then keep or discard the photos.

All analysis runs on the phone with Apple's frameworks: PhotoKit, Vision and the Foundation
Models framework (the on-device model looks at each image). Nothing is uploaded.

Status: prototype. See [docs/requirements.md](docs/requirements.md).

## Requirements

- iPhone with Apple Intelligence, iOS 27 or later
- Xcode 27 to build (Apple silicon Mac, or the hosted build below)

## Layout

| Path | What |
|---|---|
| `Packages/CullKitCore` | Platform-independent logic: near-duplicate clustering, best-shot pick, topic merging, profile-based suggestions. Unit-tested. |
| `App/Sources/Index` | SQLite index (GRDB): one row per photo, a version per stage, user decisions. |
| `App/Sources/Pipeline` | PhotoKit adapter, Vision stage, the `PhotoJudge` protocol and its Foundation Models implementation, scan orchestration. |
| `App/Sources/UI` | SwiftUI screens: status and scan, group list, group detail, note draft, summary. |
| `project.yml` | XcodeGen spec; the Xcode project is generated, not committed. |

## Building

With Xcode 27 on a Mac:

```sh
brew install xcodegen
xcodegen generate
open CullKit.xcodeproj
```

Without one: every push builds on GitHub's hosted Xcode 27 runner (`.github/workflows/ci.yml`).
The "App build" job attaches `CullKit-unsigned-ipa`, an unsigned Release build that still has
to be signed before it can be installed on a phone.

## Tests

- `swift test --package-path Packages/CullKitCore` — clustering, grouping and suggestion logic.
- The `CullKitUITests` target scans the simulator's sample library, opens a group, drafts a note
  and keeps the photos. It runs with a placeholder judge (`CULLKIT_PLACEHOLDER_JUDGE=1`), so it
  checks the plumbing, not the model's judgment. The model itself can only be tried on a real
  iPhone.

## Tuning

Thresholds live in `App/Sources/Pipeline/PipelineConfig.swift` (near-duplicate distance, topic
merge distance, minimum group size) and `Packages/CullKitCore/Sources/CullKitCore/Suggestions.swift`
(profiles). Bump `stage2Version` or the judge's `version` to recompute a stage.
