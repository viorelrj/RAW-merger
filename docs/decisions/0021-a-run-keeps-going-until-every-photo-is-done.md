# 0021. A run keeps going until every selected photo is done

- **Status:** Accepted · 2026-12-27 (merging the PR that adds this file accepts it)
- **Area:** product, design, safety
- **Supersedes:** 0018 (and adds to 0017 item 1)
- **Build:** #63

## Context

0018 sizes a run to the free space on the Mac, and the rest stay selected. In real use the owner selected many photos
and the last ones looked skipped. Most likely they were the ones that didn't fit: nothing happens to them until Convert
is pressed again. The owner asked for a continuous run instead: pick any number, and let it go on until all are done.

What the space on the Mac depends on:

- **0018 counted only the copies**, about 3.4 MB each. Photos also keeps every RAW it downloads, about 20 MB each,
  until it clears them. If it clears none, 10 GB fills up after about 430 photos, not about 2,900.
- **Whether Photos clears them in time is not known.** It is meant to when the Mac runs low, but we found no
  documented threshold and haven't measured it. A new copy can only be cleared once it has uploaded to iCloud.
  One first sign that clearing works: during a run on 2026-12-27, free space was about 12 GB at the start and still
  about 12 GB after 203 photos. With nothing cleared it would have dropped by about 4.7 GB.
- **Deleting originals frees nothing by itself.** They move to Recently Deleted and keep their space, on the Mac and
  in iCloud, until the owner empties it. No app can do that step.

So waiting works only if Photos clears its downloads. The way that doesn't depend on Photos needs the owner twice:
macOS's delete dialog, then emptying Recently Deleted.

From the code:

- PhotoKit's own "not enough space" error isn't recognised as a full disk, so such a photo is skipped instead of
  pausing the run. A dropped connection also skips the photo for good. Whether that happened in an earlier run can't be
  checked, because each run overwrites the last one's journal.
- An original edited in Photos after its copy was made still passes the check. Its edit would be lost with it.

## Decision

1. **Convert takes the whole selection.** The bar no longer says what fits. It says about how long the run takes, and
   what it adds to iCloud until Recently Deleted is emptied.
2. **Oldest first**, as in 0018 item 4.
3. **Low on space: the run waits.** Below 2 GB free it stops starting photos, says it is waiting for space on this Mac,
   and looks again every 30 seconds. At 3 GB it continues by itself. Both numbers are to be confirmed by the
   measurement in #63.
4. **While it waits, the owner can make room:** **Delete N originals** checks the finished copies again, shows macOS's
   dialog, then guides emptying Recently Deleted as today. After that the run continues with the photos left. The app
   sends one notification when it has waited 5 minutes. It never opens the delete dialog in the middle of a run by itself.
5. **One confirmation is still the normal case.** A run that never uses item 4 asks once, at the end. Each use of
   item 4 adds one confirmation and one emptying of Recently Deleted. The owner chooses each time.
6. **Temporary problems don't skip a photo.** After a full disk, the photo waits for space. After a network or iCloud
   error, it goes to the end of the queue and is tried up to 3 times. When 3 photos in a row fail that way, the run
   waits for the connection instead, tries again every minute, and those tries don't count. A photo is skipped only
   after its 3 tries, or when the photo itself can't be converted.
7. **Finish early:** while paused or waiting, **Finish with N** ends the run with the photos done so far. It goes on
   to Check and Delete originals. The photos not done are selected again in the gallery.
8. **Photos changed during the run:** an original edited after its copy was made is not deleted. It is counted as
   skipped, and both photos stay. An original deleted in Photos before its turn is skipped.
9. **Quitting or a power cut:** as today, the banner offers Resume, which continues with the photos left (0008).
10. **Nothing looks skipped that isn't.** M6 counts the photos still to do apart from the skipped ones, also while
    waiting. When a run ends, its journal is kept on this Mac, for the last 10 runs, so a skip can be explained later.
    There is still no history screen (0011 item 4).
11. **iCloud:** the app can't read the free iCloud space (0018 item 8 still holds), so it can't wait for it.

## Rejected

| Option | Why not |
|---|---|
| Keep 0018 and only fix the skips | Photos that don't fit look skipped, its estimate leaves out the RAWs Photos keeps, and the owner has to start run after run |
| Only wait | If Photos doesn't clear its downloads, the run waits forever |
| Open the delete dialog by itself whenever space is low | Dialogs in the middle of an unattended run, and nothing is freed until Recently Deleted is emptied anyway |
| Delete finished originals every few hundred photos | Same: more confirmations and no space by itself |
| Skip the photos that hit a full disk and list them | That is the problem the owner reported |

## Consequences

- The copies add to iCloud until Recently Deleted is emptied: about 3.4 GB for 1,000 photos. If iCloud fills up,
  copies stop uploading while the run goes on. Item 4 or item 7 is the way out.
- The full-disk error is a bug against 0018 and can be fixed before this is built (branch `fix/photos-out-of-space`).
- Large runs end in one large delete. The next-day check (S7) covers each round.
- The run needs a new state (a round of deletes, then converting again) in the journal and on M6.
- S2 #5 and #11, S4 #6 and #12 and S6 #1 change. S4 gains #13 to #16 and S5 gains #4.

## Conflict check

Read the vision, 0004, 0008, 0011, 0012, 0015, 0017 and 0018, S2, S4 to S7, and `screens.md`.

- **0018:** superseded. Items 4 and 8 are carried over.
- **0017 item 1** (one confirmation per run): stays the normal case. Item 5 allows more, only when the owner asks.
- **Vision principle 2** says "confirm the delete once per run". This PR adds the exception.
- **0011 item 4** (no history): kept. The old journals are files, not a screen.
- **0011 item 3:** only the current step has a button. A paused run now has two.
- **0004:** kept. The owner picks every photo, only checked originals are deleted, and macOS asks each time. "Convert
  everything" by itself stays out of scope.

No other conflict.
