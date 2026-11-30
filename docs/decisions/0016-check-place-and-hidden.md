# 0016. The check also compares a copy's place and hidden flag

- **Status:** Accepted · 2026-11-30 (merging the PR that adds this file accepts it)
- **Area:** safety, photos
- **Supersedes:** — (adds to S5 #1)

## Context

Every copy is given its original's date, place (location), favourite, hidden flag and albums (S4 #2). The check
(S5 #1) compared the date, favourite and albums, but not the place or the hidden flag, so a copy that lost either would
still pass and its original would be deleted. The owner was asked in #37 and said a copy that lost them should fail.

Both can be carried over: PhotoKit sets them on a new photo (`location`, `isHidden` on the creation request), and the
app already does. Only the check was missing.

## Decision

1. The check also compares:
   - **Place:** the copy has a location exactly when the original has one, and the two are no more than 10 m apart
     (PhotoKit may round coordinates when it saves them).
   - **Hidden flag:** the copy is hidden exactly when the original is.
2. A copy that fails either is skipped like any other failed check: its original is kept (0004 item 2).

## Rejected

| Option | Why not |
|---|---|
| Leave them out of the check | A copy could lose them and its original would still be deleted (#37) |
| Exact location match | PhotoKit may round coordinates; a rounding difference must not skip a good copy |

## Consequences

S5 #1 and the glossary's **Check** list the place and hidden flag. Builds in `PhotoStore.check`. A photo's position in an
album you arranged by hand is a separate question (#17).

## Conflict check

Read 0004, 0011 and 0014, S4 and S5. 0004 item 2 (an original is deleted only after its copy passed) is strengthened.
No conflict.
