# S6. Delete the originals and free the space

- **Requirement:** Accepted (0011) · **Build:** Partly (deleting during a run, #1, not built yet, #63)
- **Rests on:** 0003, 0004, 0011, 0015, 0021
- **Screens:** M6 Progress

**When** the copies are checked, **I want** to delete the originals and get the space back, **so that** my iCloud usage drops.

**Steps:** M6 Check passes → macOS asks to delete the originals → Empty Recently Deleted in Photos → Done.

## Acceptance criteria

1. When every copy has passed, the app asks to delete the checked originals at once; macOS's dialog is the only confirmation. Only checked originals are included. If the dialog is cancelled, the step waits with a "Delete N originals" button. During a run that is waiting for space, the owner can also do this for the photos done so far (S4 #14).
2. The next step says the space is freed only after they are deleted from Recently Deleted, that they are the newest N there, and has Open Photos.
3. The step ends with a confirm button, "I've deleted them". Pressing it checks the originals are gone; if any are still there it says how many. The step also completes by itself when the app sees them gone.
4. Done shows the space freed. The app never empties Recently Deleted itself.
5. An original in the keep album is never included, even if it joined after its copy was made.
