# S11. Clean up with one command

- **Requirement:** Accepted (0023) · **Build:** Planned
- **Rests on:** 0004, 0006, 0011, 0015, 0021, 0023
- **Screens:** Terminal → M6 Progress

**When** I've put a new batch's keepers in my RAW album, **I want** to run one command for all the others, **so that** I
don't pick the same photos a second time.

**Steps:** Photos ▸ add keepers to RAW → run the command → read the summary → y → M6.

## Acceptance criteria

1. The command takes every photo with a RAW, hidden and edited ones included, except those in the keep album and in the
   Shared Library.
2. Before anything is converted it shows: the number of photos, their first and last date, the size of their RAWs, how
   many RAWs are on this Mac, how many must be downloaded and their size, how many photos aren't uploaded to iCloud yet,
   how many are edited, and how many are left alone in the keep album and in the Shared Library.
3. A count Photos doesn't give is shown as "unknown".
4. Only y or yes starts the run. Any other answer, or no one at a Terminal to answer, ends the command with nothing
   changed. No option skips the question.
5. The run holds exactly the photos counted in the summary, less any that joined the keep album since.
6. After yes, RAW Merger opens on M6 with the run going, whether or not it was open, and the command ends. Closing
   Terminal doesn't affect the run. From there S4 to S7 apply.
7. With the keep album missing or empty, a run that hasn't finished, no Photos access, or a Mac that doesn't say which
   photos are in the Shared Library, the command says why in one line and starts nothing.
8. With nothing to convert, it says so and ends.
