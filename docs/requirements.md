# CullKit — Photo Declutter Requirements

**Version:** 0.2 (draft — supersedes the Mac/Python v0.1)
**Status:** Prototype. Items marked `[TBD]` need numbers from a real run on the phone.
**Date:** 2026-12-02

## What changed from v0.1

| v0.1 | v0.2 | Why |
|---|---|---|
| Python pipeline on the Mac via `osxphotos` | Native iPhone app, Swift + SwiftUI | Apple's Foundation Models framework is Swift-only and runs on the phone |
| Review unit: one photo, labelled with a clutter category | Review unit: a **topic group** ("Rocket launches", "Video games") decided as a whole | Deciding per group is what makes the cleanup fast |
| Outcomes: keep or remove | Outcomes per group: **discard**, **keep**, or **take notes** (then keep or discard) | Some clutter is only kept for the information in it |
| Albums in Apple Photos are the review UI | In-app group review; deletion goes through iOS's own confirmation dialog | Albums cannot express "decide this group" or note extraction |
| Index keyed by content hash | Index keyed by the Photos asset identifier | Hashing needs the full original, which iCloud-optimized storage keeps off the phone |
| Local model or cloud API for Stage 3 | Apple's on-device model only, behind a protocol | Other providers come later through the same protocol |

## 1. Purpose

Photos accumulate faster than they get cleaned up. The app analyzes the library on the phone, bundles photos into topic groups, and proposes one action per group with a stated reason. A human confirms every deletion.

Secondary goal: learning exercise in image embeddings, clustering, on-device vision-language judgment and incremental pipelines.

## 2. Scope

**In scope (prototype):**
- Still photos and screenshots in the iPhone photo library
- Analysis entirely on the device: PhotoKit, Vision, Foundation Models (iOS 27, image input)
- Topic groups as the review unit, with a suggested action and reason per group
- Note drafts generated from a group, handed to Apple Notes, Notion or any other app through the share sheet
- Persistent index so no photo is analyzed twice
- Aggressiveness profiles that change suggestions without re-analysis

**Out of scope (prototype):**
- Videos, Live Photo motion, screen recordings
- Hidden album
- Any deletion without the iOS confirmation dialog
- Other model providers and bring-your-own-key
- Direct Notion API integration (share sheet only for now)
- Background processing while the app is closed
- App Store distribution

## 3. Usage model

0. *(Planned)* Optionally tell the app in a sentence what you want to prune.
1. Open the app, pick how many recent photos to scan, start the scan. Keep the app open and the phone charging for large scans.
2. The scan is resumable: stopping or leaving the app loses nothing already analyzed.
3. Review the list of groups. Each shows a title, thumbnails, a suggested action and the reason.
4. Open a group, untick anything that does not belong, then choose: **Discard**, **Keep**, or **Take notes**.
5. Discard asks for confirmation through iOS. Photos go to Recently Deleted for 30 days.
6. Take notes drafts a note from the group; edit it, share it to Notes or Notion, then decide whether the photos stay.

## 4. Groups and suggestions

A group is a set of photos that the model assigned the same or a closely related topic. Groups smaller than the minimum size are folded into catch-all groups ("Other screenshots", "Other photos").

| Suggestion | Meaning |
|---|---|
| `discard` | Most members have low lasting value and little information worth saving |
| `takeNotes` | Enough members hold information worth saving as text |
| `keep` | Most members have high lasting value |
| `review` | Mixed; no confident suggestion |

Within a group, near-duplicate shots are stacked and the best one is marked; "remove duplicates, keep best" is offered separately.

## 5. Functional requirements

### Ingestion
- **FR-1** Read the library through PhotoKit. Reuse Apple's metadata: screenshot flag, favorite, burst identifier, capture date, dimensions.
- **FR-2** Analysis uses a downscaled rendition requested from PhotoKit, with network access allowed so iCloud-only photos still load. A photo whose image cannot be loaded is recorded as deferred with the reason, never silently skipped.

### Pipeline (cheap to expensive)
- **FR-3** *Stage 1:* metadata into the index.
- **FR-4** *Stage 2:* Vision feature print, aesthetics score, OCR for screenshots and utility images; near-duplicate clustering among photos taken close together in time; best-of-cluster by favorite, aesthetics score, resolution.
- **FR-5** *Stage 3:* the on-device model looks at the image and returns a caption, topic, kind, lasting value (1–5), whether it holds information worth saving, that information in a sentence, and a one-line reason. Runs only on photos not resolved earlier; near-duplicates inherit from their best shot.
- **FR-6** Stage 3 sits behind one protocol (`PhotoJudge`). Apple's on-device model is the only implementation for now. Any provider that leaves the device requires explicit opt-in.
- **FR-7** *Grouping:* topics are normalized and merged by sentence-embedding similarity; the most frequent topic names the group.

### Index
- **FR-8** SQLite, one row per photo, keyed by the Photos asset identifier. Stores metadata, features, the model's verdict, the user's decision, and a version per stage.
- **FR-9** A photo is reprocessed only if it is new, a stage's version was bumped (that stage only), or it is explicitly flagged.
- **FR-10** User decisions are final: a kept photo is never suggested again.

### Suggestions and output
- **FR-11** Group suggestions are computed from the index against the active profile. Switching profiles analyzes zero photos.
- **FR-12** The only writes to the photo library are deletions the user confirmed in the iOS dialog.
- **FR-13** Every suggestion carries a reason built from stored fields.
- **FR-14** A run summary: counts per stage, groups per suggestion, model speed per photo, failures and why.
- **FR-15** Note drafts are built from stored captions, extracted information and OCR text, and leave the app only through the share sheet.

### Planned: cleanup brief
- **FR-18 (planned)** On opening, the app can ask for a short text describing what the owner wants to prune ("memes, old tickets, screenshots of chats"). The brief is optional and can be changed at any time.
- **FR-19 (planned)** The brief steers suggestions, not analysis: it is matched against the captions, topics and extracted text already in the index, so changing it re-reads zero images. Groups and photos that match are marked "matches your brief" and ranked first; in the conservative profile a match raises a suggestion at most to "needs a look" unless the stored verdict already supports discarding.
- **FR-20 (planned)** The brief never lowers protection: favorites and photos the owner kept stay excluded.

### Configuration
- **FR-16** Profiles `conservative` (default), `balanced`, `aggressive` as threshold sets.

### Robustness
- **FR-17** Every result is committed as computed; an interrupted scan resumes where it stopped.

## 6. Non-functional requirements

- **NFR-1 Safety:** no deletion without the iOS confirmation dialog; originals are never modified.
- **NFR-2 Privacy:** nothing leaves the device during analysis. Note text leaves only when the user shares it.
- **NFR-3 Precision over recall** in the conservative profile.
- **NFR-4 Performance:** `[TBD]` seconds per photo for Stage 3 on iPhone 17 Pro; target scan size per session follows from that.
- **NFR-5 Portability:** clustering, grouping and suggestion logic live in a package with no Apple-only dependencies and are unit-tested.
- **NFR-7 Interface:** follows Apple's Liquid Glass design by using standard components (navigation and bottom toolbars, sheets, system button styles) rather than custom bar backgrounds. Photos are the content layer and run edge to edge beneath the controls; custom glass effects are used sparingly.
- **NFR-6 Model limits:** the on-device context window is 4096 tokens, so each photo gets its own session and note drafts are built in chunks.

## 7. Architecture

```
PhotoKit ──► Stage 1 metadata ──► Stage 2 Vision (feature print, aesthetics, OCR)
                                        │
                                        ▼
                         near-duplicate clusters + best shot
                                        │
                                        ▼
                Stage 3 Foundation Models (image in, structured verdict out)
                                        │
                                        ▼
            SQLite index ──► topic grouping ──► profile thresholds ──► group suggestions
                                        │
                                        ▼
        Group review (SwiftUI): Discard (iOS confirms) · Keep · Take notes (share sheet)
```

**Guardrails:**
1. Never delete without the iOS confirmation dialog.
2. Never modify originals.
3. Never re-analyze what the index holds at current stage versions.
4. Never send images or text off the device without an explicit user action.

## 8. Building and installing

Xcode 27 is required for image input and does not run on Intel Macs. The repository therefore builds on GitHub's hosted Xcode 27 machines. Getting the build onto the phone is an open decision (OD-1).

## 9. Success criteria

- **SC-1** Groups match the owner's sense of "these belong together" on a sample of `[TBD]` photos.
- **SC-2** In the conservative profile, no group suggested for discard contains a photo the owner wants to keep.
- **SC-3** Stage 3 speed makes a `[TBD]`-photo scan practical in one sitting.
- **SC-4** Re-scanning an unchanged library analyzes zero photos.
- **SC-5** Every suggestion can be explained from its stored reason.

## 10. Open decisions

| # | Decision | Resolves via |
|---|---|---|
| OD-1 | How builds reach the phone: paid Apple Developer account with TestFlight, or sideloading with a free Apple ID | Owner decision |
| OD-2 | Stage 3 speed and judgment quality on real photos | First scan of ~100 photos |
| OD-3 | Thresholds: near-duplicate distance, topic merge distance, profile cut-offs | Tune after the first scan |
| OD-4 | Near-duplicates saved far apart in time (re-saved images) | Later: full-library similarity search |
| OD-5 | Direct Notion integration instead of the share sheet | After the share-sheet flow is tried |
| OD-6 | Long scans in the background | After speed is known |
| OD-7 | Other model providers / bring-your-own-key | After the Apple-only version is judged |
| OD-8 | Cleanup brief: match by sentence embedding, by a text-only model call per group, or both | After the first scan shows what captions and topics look like |
