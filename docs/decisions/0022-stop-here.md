# 0022. Stop here ends a run early and deletes the originals done so far

- **Status:** Accepted · 2026-12-28 (merging the PR that adds this file accepts it)
- **Area:** product, design, safety
- **Supersedes:** — (extends 0021 item 7, and replaces its name "Finish with N")
- **Build:** #63

## Context

The owner sometimes has to turn off the Mac halfway through a run. They want to stop there and go straight to deleting
the originals of the photos already converted. 0021 item 7 has this as "Finish with N", but only while a run is paused
or waiting, so it takes two presses while converting, and the name doesn't say that it stops anything.

## Decision

1. **Stop here** is on M6 from the start of a run until its last photo is converted: while converting, paused, waiting
   for space or the connection, and during a round. It sits next to Pause or Continue, as the secondary button.
2. **What it does:** the run finishes the photos already in progress (at most 9, usually a few seconds; longer if one is still downloading),
   converts no more, checks all finished copies again, and opens macOS's delete dialog for their originals. Then Empty
   Recently Deleted and Done, as in any run. There is no confirmation of its own: nothing is deleted before macOS's
   dialog.
3. **The photos not converted** keep their originals, have no copy, count as not converted (not as skipped), and are
   selected again in the gallery after Done.
4. **Turning off the Mac:** the stop is written in the journal at once. After quitting, Resume goes on with the step the
   run was at and converts nothing more. Emptying Recently Deleted can wait until later, and M6 says so.
5. **Don't Allow** in macOS's dialog deletes nothing. M6 then offers Delete N originals, and **Keep converting**, which
   takes the stop back.
6. **Nothing converted yet:** the run ends at once, with nothing to delete.

## Rejected

| Option | Why not |
|---|---|
| Keep "Finish with N", only while paused or waiting | Two presses when you're in a hurry, and "Finish" can read as "finish all of them" |
| Drop the photos in progress to stop sooner | Saves seconds, and could leave a copy in Photos that the journal doesn't know about |
| Ask "Stop here?" first | macOS already asks before anything is deleted, and Keep converting takes it back |
| Close the photos not done out of the selection | The owner would have to find them again |

## Consequences

- M6 has two buttons while converting. When Cancel… (0012, #22) is built it makes three, so their layout needs another look then.
- Stop here keeps the copies and deletes originals. Cancel… does the opposite. The words must stay that far apart.
- S4 #15 changes. The journal gets a field for the stop; journals from older versions still open.

## Conflict check

Read the vision, 0004, 0008, 0011, 0012, 0017 and 0021, S4 to S6, and `screens.md`.

- **0021 item 7:** the same way out, now also while converting, under a new name. The rest of 0021 holds.
- **0011 item 3** (only the current step has a button): kept, but the current step now has two, as 0012 and 0021
  already allow.
- **0004:** kept. Only originals whose copy passed both checks are offered, and macOS asks.

No other conflict.
