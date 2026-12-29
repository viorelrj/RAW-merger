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
2. Before anything is converted it shows: the number of photos, their first and last date, about how long the run takes,
   the space saved once Recently Deleted is emptied, how many times macOS will ask to delete and the free space that is
   based on, how many are edited, and how many are left alone in the keep album and in the Shared Library.
3. The number of delete prompts is a range when it depends on whether Photos clears its downloads, and never below 1.
   With less than 2 GB really free, it says the run must wait for space first.
4. Only y or yes starts the run. Any other answer, or no one at a Terminal to answer, ends the command with nothing
   changed. No option skips the question.
5. The run holds exactly the photos counted in the summary, less any that joined the keep album since.
6. After yes, RAW Merger opens on M6 with the run going, whether or not it was open, and the command ends. Closing
   Terminal doesn't affect the run. From there S4 to S7 apply.
7. With the keep album missing or empty, a run that hasn't finished, no Photos access, or a Mac that doesn't say which
   photos are in the Shared Library, the command says why in one line and starts nothing.
8. With nothing to convert, it says so and ends.
9. A shoot (two or more photos with a RAW, on the same day or days in a row) whose last photo is at most 14 days old,
   with no photo in the keep album, is listed in a warning right above the question, with its dates and count. One kept
   photo in it, or an older last photo, means no warning.
10. `--recent-days N` changes the 14 days, and 0 turns the warning off. `--dry-run` shows the same summary and ends
    without asking. `--skip-unsorted` leaves the shoots of #9 out of the run and says how many photos that is.
11. `--help` and `man rawmerger` give the same text: what the command does, every flag, examples, and why it can refuse.
    An unknown flag or a bad value is an error that starts nothing.
