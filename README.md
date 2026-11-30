# RAW Merger

A Mac app that frees iCloud Photos space by dropping the RAW half of RAW+JPEG pairs you don't plan to edit.

Status: the app is built (gallery, progress, settings, Share from Photos, keep album); the first live run on a sample
batch is issue #1. What each screen does is in [docs/screens.md](docs/screens.md). Start with [docs/HANDOFF.md](docs/HANDOFF.md) and
[CLAUDE.md](CLAUDE.md); how we work is in [docs/how-we-work.md](docs/how-we-work.md).

## Build

```bash
xcodegen generate
xcodebuild -project RAWMerger.xcodeproj -scheme RAWMerger -derivedDataPath build -allowProvisioningUpdates build
open build/Build/Products/Debug/RAWMerger.app --args --scan --out "$PWD/reports"
```

## Development tools

Window ▸ Test Lab (⌥⌘L) runs manual scenarios on the album `RAW-merger Test` only, and holds the proof-of-concept
tabs (Inventory, the keep-JPEG experiment, Render test). `--poc` opens those tabs directly. See CLAUDE.md for every
launch argument.
