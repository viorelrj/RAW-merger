# S2. Pick photos and convert them

- **Requirement:** Accepted (0011) · **Build:** Partly (#8 not built yet, #22; #5, #7 and #11 as changed by 0018 not built yet, #51)
- **Rests on:** 0004, 0006, 0011, 0012, 0013, 0015, 0018
- **Screens:** M3 Gallery

**When** I know which photos I won't edit, **I want** to select them in one grid and press one button, **so that** converting takes no thought.

**Steps:** open the app → M3 → select → Convert → M6.

## Acceptance criteria

1. The app opens on M3, with no toolbar: a grid of every photo with a RAW (RAW-only and RAW+JPEG/HEIC), newest first, grouped by month. Hidden photos are included.
2. Shared Library photos are not shown. Edited photos are shown and converted with their edit baked in.
3. Without Photos access, M3 shows one line and an Allow access button instead of the grid.
4. Click selects, shift-click selects a range, a month's Select selects the month; keyboard works (arrows, shift, space).
5. With a selection, a floating bar shows "N selected", the space freed, the extra iCloud space the run needs until Recently Deleted is emptied, the Mac disk it needs, and Convert. When only some of the selected photos fit on this Mac (0018), it says how many fit, what those free and how much space the Mac has, and the button reads "Convert N" with that number.
6. Convert starts at once with the quality from Settings; there is no review step.
7. If the run can't start, the bar says why in one line and Convert is disabled: a run that hasn't finished (0011 item 4), or this Mac doesn't say which photos are in the Shared Library (0006).
8. About 2 s after the selection stops changing, the originals of the newest selected photos not yet on the Mac start downloading through Photos, at most 20 photos or 1 GB at a time; deselected photos' downloads are cancelled. The app writes no files of its own for this (0012).
9. Photos in the keep album are greyed out with a "Kept" label, and click, shift-click, a month's Select and the keyboard never select them.
10. Without a keep album, a sheet asks for one on the first launch. Convert asks while the album is missing or empty, until "Convert without keeping any".
11. "Convert N" converts the N oldest selected photos that fit, and the rest are still selected after Done. When none fit, the bar says how much space is free and how much is needed, and Storage Settings… takes the place of Convert (0018).
