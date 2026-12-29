# Screens and how they link

Every screen of the Mac app, how you get to it, what it can show, and where each action leads. The stories that walk
through them, with acceptance criteria, are in `docs/requirements/`. Decisions are in `docs/decisions/`; the detailed
flow is in `docs/ux-flows.md`. Visuals are on the [design canvas](https://claude.ai/artifact/9SQMZfBqYLHcCPpjBqHWro)
(Liquid Glass, checked against Apple's HIG: glass only on the floating bar and banner).

Status: **Built** = in the app as described (the build PR implementing 0011). **Designed** = agreed in a doc, not built yet. **Planned** = proposed in
the PRD, not agreed yet. **Gap** = nobody has designed it. Keep this file in step with the code (see CLAUDE.md).

The PoC tabs (Inventory, Test lab, Render test) are development tools, not part of this map.

## Map (0011)

```mermaid
flowchart LR
  P[Photos ▸ Share ▸ RAW Merger] -->|photos selected| M3[M3 Gallery]
  M3 -->|select, Convert| M6[M6 Progress]
  T[Terminal: cleanup command, planned 0023] -->|summary, yes| M6
  M6 -->|Done| M3
  M6 -->|Stop here, macOS confirms, Done: the rest selected| M3
  M6 -->|Cancel…, macOS confirms| M3
  M3 -->|banner: Resume| M6
  M3 -->|banner: Undo, macOS confirms| M3
  M3 -.->|app menu, ⌘,| M12[M12 Settings]
  M3 -.->|no keep album, or empty at Convert: sheet, 0015| M3
```

## Screens

| ID | Screen | Reached from | States | Actions → goes to | Status |
|---|---|---|---|---|---|
| M3 | Gallery | Launch; Done on M6; Photos ▸ Share ▸ RAW Merger (0013) | No toolbar. No Photos access (one line + Allow access) / first scan: photos appear as they're found, newest first, with a small floating “Finding more photos with a RAW… N%” line / grid by month; photos in the keep album greyed out with “Kept” (0015) / keep album sheet (0015): first launch without the album (Create album “RAW” or Not now), once it exists (how to fill it, Open Photos, Done), at Convert while it's missing or empty (Convert without keeping any) / selection with floating bar (count, space freed, about how long it takes, space needed in iCloud) / can't start (one-line reason: a run that didn't finish, Shared Library unknown) / banner: "Selected N of M photos from Photos" (0013) / banner: last run didn't finish / banner: next-day check found a problem | Select (click, shift-click, month, arrows + shift + space) · Convert → M6 · Resume → M6 · Undo… → macOS confirm · next-day banner: Delete N again → macOS confirm, OK | Built (S2, S4, S7 partly #36, S8, S10); fetch while selecting Planned (0012, #22) |
| M6 | Progress | Convert; Resume; the cleanup command after its summary is confirmed (Planned, 0023) | Steps Convert → Check → Delete originals → Empty Recently Deleted → Done; only the current step is expanded. Converting (N of M, time left, how many to do and skipped; Pause, Stop here; paused: Continue, Stop here; paused because the journal can't be written) / stopping (finishing the photos in progress, 0022) / low on space, giving macOS a few minutes (0021) / waiting for space with no photo done yet (how much is free, Storage Settings…, Stop here) / waiting for the connection (Pause, Stop here) / checking / Planned (0012, #22): Cancel… while converting, checking or before the delete dialog is confirmed, then cancelling (macOS asks to delete N copies; then back to M3 with a notice) / checking the copies once more right before the delete dialog / macOS asks to delete N originals (cancelled: Delete N originals; halfway through a run also Stop here, and it continues by itself with 3 GB free; after Stop here also Keep converting) / waiting for Recently Deleted (Open Photos, I've deleted them; halfway through a run also Stop here, and that it then converts the rest; after Stop here, that this can wait) / done (space freed; after Stop here, how many weren't converted and are selected again) | Pause / Continue · Stop here → Check, then macOS delete dialog · Keep converting (after Stop here and Don't Allow) · Storage Settings… → System Settings · Cancel… → macOS confirm → M3 (Planned, 0012) · macOS delete dialog (automatic after Check) · Delete N originals (after Don't Allow) · Open Photos · I've deleted them · Done → M3 | Built (S4, S5, S6); low on space not confirmed on a real Mac (0021, #63); Cancel… Planned (0012, #22) |
| M12 | Settings | App menu, ⌘, (own window) | Quality: levels 60/75/90/100 as crops of one spot beside the original, with size and share of the RAW; loading; can't render a sample | Choose quality · drag a crop to move the spot · Use another photo (next recent pair) | Built (S9) |
| M1, M2, M4, M5, M7–M11 | — | Dropped or folded into M3/M6 by 0011 | | | — |

## Gaps

- The canvas uses placeholder tiles instead of real photos, and has no dark mode yet. The built app follows the
  system appearance; screenshots of the built screens are in the build PR.
- M6 has no list of skipped photos and why; the journal holds the reasons. Copies that fail their check stay in the
  library (in the converted album) until Undo or by hand. Issues #14 and #15.
- Planned (0012, #22): Cancel… on M6 and fetching selected RAWs while selecting on M3. Not built yet.
- Runs of any size, rounds when space is low (0021) and Stop here (0022): the code is written but hasn't been built or run on the Mac, and nobody has seen these states of M6 on screen (#63).
- Planned (0023): the cleanup command, which starts a run from Terminal and opens M6. Not built yet.
- With Cancel… (0012), M6 would have three buttons while converting; not designed.
- The PoC tabs open with the `--poc` launch argument, or in the Test lab (development only).

## Development tools (not part of the map)

| Window | Reached from | What it does |
|---|---|---|
| Test Lab | Window ▸ Test Lab (⌥⌘L) | Runs the real conversion on the photos in the album “RAW-merger Test” only: step by step (stops after each photo and before each step), all at once, or quitting after the first copy to test Resume. Buttons for Next step, Pause, Undo…, I've deleted them, Run next-day check now, Open Photos. A table shows each photo's state as Photos has it now (original, journal step, copy, check), with what to look for in Photos at the current step. Lens repair (0019): Find copies, Try 3, Repair the rest, Delete old copies (macOS confirms), with what was left alone. Its second tab holds the PoC validation tabs. Rests on 0004 item 5. |
