# 0017. One confirmation per run, and no wait before deleting

- **Status:** Accepted · 2026-12-27 (merging the PR that adds this file accepts it). Item 1 changed by 0021: one confirmation per round
- **Area:** product, safety
- **Supersedes:** 0014

## Context

The vision's principle 2 said "you choose the photos and confirm every delete in macOS's own dialog". That reads as
one confirmation per photo. The app already asks once per run: after every copy has passed, it asks to delete all the
checked originals in one macOS dialog (0011 item 3). The owner asked for the principle to say so, and for the wait
before deleting to go for good. 0014 removed the 5-minute wait only provisionally.

## Decision

1. **One confirmation per run.** The originals whose copies passed are deleted together, after one macOS dialog. Never
   one dialog per photo, and never a delete without that dialog (0004 item 3).
2. **No wait before deleting.** Every copy is checked again right after the last one is made, and right before the
   dialog (as built for #29). No timer, and it no longer comes back if a RAW reappears: the next-day check (S7) is the
   safety net after the delete.
3. The vision's principle 2 now reads: "you choose the photos and confirm the delete once per run, in macOS's own
   dialog."

## Rejected

| Option | Why not |
|---|---|
| Keep 0014 provisional | The owner decided it for good |
| One dialog per photo | Hundreds of dialogs for one run; it adds no safety, since every original in the dialog was checked |

## Consequences

0014 is superseded. S5 #2 now rests on 0017. No code changes: the app already asks once and has no wait (built for 0014
and #29).

## Conflict check

Read the vision, 0004, 0011, 0014 and 0015, S5, S6 and S7. 0004 item 3 (removal goes through PhotoKit, so macOS asks)
holds: one ask covers the run. 0011 item 3 (macOS's dialog is the only confirmation) holds. No other conflict.
