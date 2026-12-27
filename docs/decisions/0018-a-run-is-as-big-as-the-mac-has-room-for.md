# 0018. A run is as big as this Mac has room for

- **Status:** Accepted · 2026-12-27 (merging the PR that adds this file accepts it)
- **Area:** product, design, safety
- **Supersedes:** — (replaces "Up to 500 photos per run" in 0011 item 2, and changes 0011 item 8)

## Context

Above 500 photos the floating bar says "Up to 500 at a time" and turns Convert off. The owner has to work out what to
deselect, and the number has nothing to do with space. It was set in 0010 so that a failure couldn't hit thousands of
photos at once. Since then every photo is journaled, checked and skipped on its own (0008, 0011), so that reason is
weaker.

The owner asked to limit a run by the available space instead, and chose "Convert what fits" over a continuous run and
over keeping 500 with a better button (sketches: [Selection limit options](https://claude.ai/artifact/B42azzri1be3dWLqVtAXet)).

What the app can know:

- **Mac:** the free space, which macOS reports including what it can clear. Copies average about 3.4 MB at quality 90
  (40 selected photos: 137.7 MB), so 16 GB free fits roughly 4,000 photos.
- **iCloud:** we found no supported way for an app to read the free iCloud space. The app can only say how much a run adds.

## Decision

1. **No fixed number.** A photo fits while the copies' estimated size, plus 2 GB kept free, stays within the free space
   on this Mac. The 2 GB covers the few RAWs being downloaded and backed up at a time.
2. **Everything fits:** the bar and Convert are as they are today.
3. **Some fit:** the bar says how many fit, what that frees, and how much space the Mac has. The button carries the
   number: **Convert 1,160**. It is never turned off just because too much is selected.
4. **Oldest first.** The photos that fit are the oldest selected ones. The owner is surest about old photos, and keeps
   recent RAWs for editing (vision, "Who it's for").
5. **The rest stay selected** when the run starts, so after Done the bar offers them again. The selection isn't kept
   when the app quits, as today.
6. **None fit:** Convert is replaced by **Storage Settings…**, which opens macOS's storage settings, and the bar says
   how much is free and how much is needed.
7. **Low on space during a run:** the app looks at the free space before each photo. Below 1 GB the run pauses, says
   why, and offers Continue. The remaining photos are not marked as skipped.
8. **iCloud:** the bar keeps saying how much the run adds until Recently Deleted is emptied. It never claims to know
   what is free there.

## Rejected

| Option | Why not |
|---|---|
| Keep 500, with "Convert first 500" | The number still means nothing to the owner |
| A continuous run that waits for space and ends in one delete | The owner preferred runs sized to fit |
| Turn Convert off and explain | Leaves the owner to work out what to deselect; the problem this decision fixes |
| Count every RAW to be downloaded as space needed | The app keeps only a few backups at once, and Photos can clear its own downloads. It would shrink runs about sevenfold. Item 7 covers the case where Photos doesn't clear them in time |

## Consequences

- Build: #51. Runs can hold thousands of photos, so before the build counts as done these are tried on photos the owner
  picks:
  - whether Photos clears its downloaded RAWs while a run is going;
  - whether one macOS delete dialog copes with that many (the largest in the test log is 254);
  - whether writing the whole journal at every step stays fast (it grows with the run).
- Today a full disk makes each remaining photo fail and count as skipped. Item 7 fixes that.
- One Share from Photos still takes up to 500 photos (0013, S10): a limit of the Share extension, not of a run.
- S2 #5 and #7 change, S2 gains #11, S4 gains #12. `docs/screens.md` M3 and M6 change.

## Conflict check

Read the vision, 0004, 0008, 0010 to 0013, 0015 and 0017, S2, S3 (rejected), S4, S6, S10 and `screens.md`.

- **0011 item 2** sets 500 per run. This decision replaces that sentence; the rest of item 2 stands.
- **0011 item 8** shows space problems only when they block. The bar now also speaks up when only part of the selection
  fits.
- **0004 and vision principle 2:** kept. Only photos the owner selected are converted, and the button says how many.
- **0017:** kept. One confirmation per run.
- **0012** (planned): its rejected-options table mentions a 500-photo selection as an example only. No conflict.
