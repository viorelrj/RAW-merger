# 0023. A cleanup command converts everything outside the keep album, after you confirm its summary

- **Status:** Accepted · 2026-12-29 (merging the PR that adds this file accepts it)
- **Area:** product, safety, app
- **Supersedes:** — (changes 0004 item 1)
- **Build:** not started

## Context

The big cleanup is nearly over. The owner wants to go through smaller batches now and then, put the photos to keep in
the special album, and run a script that does the rest. Picking the same photos again in the gallery adds nothing then:
sorting them was the pick.

0004 item 1 and the vision's principle 2 rule this out today: only photos picked in the app, no "convert everything".

Facts it rests on:

- The app already has that album: the keep album, named RAW (0015). Its photos are never converted or deleted.
- **It can't run unattended.** macOS asks before an app deletes photos, and we found no supported way around it. No app
  can empty Recently Deleted.
- **Photos not sorted yet look like photos to convert.** On 2026-12-29 the last scan had 831 photos with a RAW outside
  the Shared Library, 510 of them from the last 30 days. That includes any that are in the keep album.
- `PHAssetResource` has `isLocallyAvailable` and `isInCloud` on the owner's macOS. They are undocumented, and their
  values haven't been checked on real photos.

## Decision

1. **One command**, run in Terminal, takes every photo the gallery could convert: pairs and RAW-only photos, hidden and
   edited ones included. Photos in the keep album and in the Shared Library are left alone.
   **Assumed, to confirm in review:** the special album the owner means is the keep album, holding the photos to *keep*.
2. **It reads the library first, then shows a summary and waits for a yes** (decided by the owner). Nothing is converted
   before that, and anything but y or yes ends it. The summary has:
   - how many photos, their first and last date, and the size of their RAWs;
   - **synced and not synced**: how many are already uploaded to iCloud, and how many aren't yet (the owner's meaning).
     Both kinds are converted;
   - as a detail, how many RAWs must first be downloaded to this Mac, and their size;
   - when Photos doesn't say, a count is "unknown", never a guess;
   - how many are edited, because their edit is baked in (0011 item 2a);
   - how many are left alone, in the keep album and in the Shared Library.
3. **The yes covers the photos in the summary and no others.** A photo added to the library after it isn't in the run. One
   that joins the keep album meanwhile is left alone, as in any run (0015 item 5).
4. **Then RAW Merger opens on its Progress screen and the command ends** (proposed, for the owner to confirm in
   review). From there it is a run like any other: the quality from Settings, oldest first, Pause, Stop here, the
   checks, macOS's delete dialog and the Recently Deleted step.
5. **It refuses, and says why in one line,** when:
   - the keep album is missing or empty, even after "Convert without keeping any" in the app. Otherwise renaming the
     album would offer the whole library;
   - a run hasn't finished (0011 item 4);
   - Photos access is missing, or this Mac doesn't say which photos are in the Shared Library (0006).
6. **No way to skip the question.** There is no "yes" option, and without a person at a Terminal to answer it shows
   the summary and ends. No link or other app can start a run through it either.

## Rejected

| Option | Why not |
|---|---|
| Start right away, without a summary | Photos not sorted yet would be converted unseen |
| Start right away, but skip photos from the last N days | The owner chose the summary; its dates show the same thing |
| Run on a schedule | It would stop at macOS's dialog anyway, and nobody would have seen the summary |
| Progress in Terminal (proposed) | Pause, Stop here, the delete step and the Recently Deleted guide would have to be built twice, and closing Terminal would stop the run |
| An album of photos to convert | The keep album already does this the other way round, and two albums with opposite meanings are easy to mix up |

## Consequences

- 0004 item 1 now reads: only photos the owner picked in the app, or confirmed in this command's summary. Its other
  items hold. The vision's principles 1 and 2 and the guardrail in `CLAUDE.md` say the same.
- The keep album matters more. A photo you forgot to put in it is converted once you say yes. Until Recently Deleted is
  emptied, its original can still be recovered there.
- The two sync properties are checked on real photos, read-only, before the summary shows them, and go in `RISKS.md`.
- New story S11. M6 gets a second way in (`screens.md`).

## Conflict check

Read the vision, 0004, 0006, 0008, 0011, 0013, 0015, 0017, 0021 and 0022, S2, S4, S6, S10 and `screens.md`.

- **0004 item 1:** conflicts; changed as above. Items 2 to 5 hold.
- **Vision:** principles 1 and 2 conflict, and are changed in this PR. "Automatic rules" stay out of scope: nothing runs
  by itself.
- **0011 items 1 and 2** (the gallery is the app; select, then one button): the command is a second way to start a run.
  The gallery doesn't change.
- **0015 item 3** ("Convert without keeping any"): stays in the app and doesn't apply to the command.
- **0013** (a share only selects): kept.

No other conflict.
