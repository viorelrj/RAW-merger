# 0021. A run keeps going until every selected photo is done

- **Status:** Accepted · 2026-12-27 (merging the PR that adds this file accepts it)
- **Area:** product, design, safety
- **Supersedes:** 0018 (and changes 0017 item 1)
- **Build:** #63
- **Extended by:** [0022](0022-stop-here.md) (item 7: Stop here, also while converting)

## Context

0018 sizes a run to the free space on the Mac, and the rest stay selected. In real use the owner selected many photos
and the last ones looked skipped. Most likely they were the ones that didn't fit: nothing happens to them until Convert
is pressed again. The owner asked for a continuous run instead: pick any number, and let it go on until all are done. For a full Mac, the owner chose to be asked to delete each time, over waiting with a button to make room, and over
only waiting.

What the space on the Mac depends on:

- **0018 counted only the copies**, estimated at about 3.4 MB each (2.5 MB in the run below). Photos also keeps every RAW it downloads, about 20 MB each,
  until it clears them. If it clears none, 10 GB fills up after about 430 photos, not about 2,900.
- **Whether Photos clears them in time is not known.** It is meant to when the Mac runs low, but we found no
  documented threshold and haven't measured it on a nearly full Mac. A new copy can only be cleared once it has uploaded to iCloud.
- **A first measurement is good.** In a whole run on 2026-12-27 (2,261 photos, none skipped), 44.3 GB of RAWs were
  downloaded and 5.7 GB of copies added, yet the space really free stayed between 11.9 and 16 GB. So the downloads
  didn't pile up. We haven't seen what happens when far less is free.
- **macOS reports two numbers.** When 11.9 GB was really free, it reported 25.6 GB counting what it says it can clear.
  Over the run that second number fell from 27.9 to 23.2 GB, about as much as the copies added. 0018 uses the second. It is a promise, not room: a write can fail while it still looks large.
- **Deleting originals frees nothing by itself.** They move to Recently Deleted and keep their space, on the Mac and
  in iCloud, until the owner empties it. No app can do that step.

So waiting works only if Photos clears its downloads. The way that doesn't depend on Photos needs the owner twice each
time: macOS's delete dialog, then emptying Recently Deleted.

From the code:

- PhotoKit's own "not enough space" error isn't recognised as a full disk, so such a photo is skipped instead of
  pausing the run. A dropped connection also skips the photo for good. Whether that happened in an earlier run can't be
  checked, because each run overwrites the last one's journal.
- An original edited in Photos after its copy was made still passes the check. Its edit would be lost with it.

## Decision

1. **Convert takes the whole selection.** The bar no longer says what fits. It says about how long the run takes
   (that run did about 28 photos a minute), and
   what it adds to iCloud until Recently Deleted is emptied.
2. **Oldest first**, as in 0018 item 4.
3. **Low on space: the run asks to delete what is done.** Below 2 GB really free it stops starting photos and finishes
   the ones in progress. macOS then gets up to 5 minutes to clear space by itself, as long as it says it can; at 3 GB
   really free the run just continues. If that doesn't happen, or there is nothing left to clear, the run checks all
   finished copies again and opens macOS's delete dialog for their originals by itself,
   and guides emptying Recently Deleted as today. This is one **round**. The app sends a notification when it opens the
   dialog, so an unattended run doesn't sit there unnoticed.
4. **Then it continues by itself**, without pressing Convert again, once the round's originals have left Recently
   Deleted and 3 GB is really free. It looks every 30 seconds.
   - **Which number:** 2 GB and 3 GB are always the space really free (`volumeAvailableCapacity`), because only that
     prevents a full disk. The number that includes what macOS can clear
     (`volumeAvailableCapacityForImportantUsage`) decides one thing: whether the 5 minutes are worth waiting. Below
     2 GB there too, the run asks at once.
   - 2 GB, 3 GB and 5 minutes are to be confirmed by the measurement in #63.
   - Don't Allow in macOS's dialog deletes nothing. The run waits with a Delete N originals button, and continues by
     itself if 3 GB is really free again.
   - When no photo is done yet, there is nothing to delete. M6 says how much space is free and offers Storage Settings….
5. **One confirmation per round, not per run.** A run that never gets low on space has one round, at the end, as today.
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
| Wait, with a button to make room | The owner chose to be asked right away |
| Delete finished originals every few hundred photos | Confirmations that aren't needed while there is space |
| Skip the photos that hit a full disk and list them | That is the problem the owner reported |

## Consequences

- The copies add to iCloud until Recently Deleted is emptied: about 3.4 GB for 1,000 photos. If iCloud fills up,
  copies stop uploading while the run goes on. Finishing early (item 7) is the way out.
- The full-disk error is a bug against 0018 and can be fixed before this is built (branch `fix/photos-out-of-space`).
- If macOS keeps clearing downloads as in the first measurement, most runs never get low on space and finish with one
  confirmation. A run that does stops until the owner confirms and empties Recently Deleted.
- The next-day check (S7) covers each round.
- The run needs a new state (a round of deletes, then converting again) in the journal and on M6.
- S2 #5 and #11, S4 #6 and #12 and S6 #1 change. S4 gains #13 to #16 and S5 gains #4.

## Conflict check

Read the vision, 0004, 0008, 0011, 0012, 0015, 0017 and 0018, S2, S4 to S7, and `screens.md`.

- **0018:** superseded. Items 4 and 8 are carried over.
- **0017 item 1** (one confirmation per run): changed to one per round. Its item 2 (no wait before deleting) holds.
- **Vision principle 2** says "confirm the delete once per run". This PR changes it to once per round.
- **0011 item 4** (no history): kept. The old journals are files, not a screen.
- **0011 item 3:** only the current step has a button. A paused run now has two.
- **0004:** kept. The owner picks every photo, only checked originals are deleted, and macOS asks each time. "Convert
  everything" by itself stays out of scope.

No other conflict.
