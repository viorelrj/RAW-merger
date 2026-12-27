# S4. Convert, and recover if it stops

- **Requirement:** Accepted (0011) · **Build:** Partly (#10 not built yet, #22; #6 and #12 to #16 as changed by 0021 not built yet, #63)
- **Rests on:** 0003, 0004, 0008, 0009, 0011, 0012, 0015, 0021
- **Screens:** M6 Progress, M3 banner

**When** I press Convert, **I want** the copies made safely even if the Mac shuts down, **so that** nothing is lost.

**Steps:** Convert → M6 Convert step → Check.

## Acceptance criteria

1. Each photo's RAW is copied to a temporary folder just before it is converted and deleted as soon as its copy passes the check; no more than a few photos are backed up at once.
2. An edited photo's copy is Photos' rendered edit, saved as HEIC at the chosen quality. Every other copy is one HEIC (Apple render, the quality from Settings, 90 by default) with the RAW's date, camera, lens and GPS, and the original's date, location, favourite, hidden flag, albums, title, caption and keywords.
3. Every copy joins the album "Converted by RAW Merger".
4. No copy is byte-identical to a file Photos already has. No original is changed during conversion.
5. M6 shows "N of M" and a bar; Pause works. The Mac does not sleep while converting.
6. A photo that can't be converted is skipped and counted; its original is left alone. Temporary problems are not a reason to skip (#12, #13).
7. The journal is written before and after every step of every photo.
8. If a run stops before Done (crash, power cut, quit, a step left undone), M3 shows a banner until it is resolved: "Last run didn't finish." with where it stopped (for example "N of M converted. Originals untouched.") and Resume and Undo….
9. Resume continues from the journal without converting anything twice. Undo deletes the copies the run made (macOS confirms; they go to Recently Deleted, and the banner says how many) and leaves the originals as they were; after originals were deleted, Undo first asks the owner to recover them in Photos.
10. While converting, checking, or before macOS's delete dialog was confirmed, M6 offers Cancel… next to Pause. It stops the run, deletes the copies made so far (macOS confirms; M6 says how many are now in Recently Deleted), leaves the originals as they were, and deletes the run's backups and journal. Cancelling macOS's dialog leaves the run paused with nothing deleted. Not offered once originals were deleted (0012).
11. A run never includes a photo in the keep album, and skips one that joins before its copy is made.
12. When this Mac has less than 2 GB really free (not counting what macOS says it can clear), or a photo fails because the disk is full, no new photo is started. If 3 GB is really free again within 5 minutes, the run continues. Otherwise, or at once when macOS has nothing left to clear (under 2 GB counting that too), the finished copies are checked again and macOS's delete dialog opens for their originals, with a notification. No photo is marked as skipped for lack of space (0021).
13. After a network or iCloud error, a photo goes to the end of the queue. It is skipped only after 3 failed tries. After 3 such errors in a row, the run waits for the connection and tries again every minute, without counting those tries (0021).
14. After such a delete, M6 guides emptying Recently Deleted (S6). The run then continues by itself with the photos left, once those originals are gone from there and 3 GB is really free, checked every 30 seconds. After Don't Allow it waits with Delete N originals, and continues by itself if 3 GB is really free again. With no photo done yet, M6 says how much is free and offers Storage Settings… (0021).
15. While paused or waiting, Finish with N ends the run with the photos done so far and goes on to Check. The photos not done are selected again on M3 (0021).
16. M6 shows how many photos are still to do apart from how many were skipped, also while waiting for space. The journals of the last 10 runs are kept on this Mac (0021).
