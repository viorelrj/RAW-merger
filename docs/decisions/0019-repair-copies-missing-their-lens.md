# 0019. Repair copies that are missing their lens

- **Status:** Accepted · 2026-12-27 (merging the PR that adds this file accepts it)
- **Area:** photos, safety
- **Supersedes:** —

## Context

Photos shows a photo's lens from EXIF's LensModel. Panasonic RW2 files keep the lens name only in ExifAux, which a
HEIC can't carry. Copies made before #46 lost it entirely. Copies made between #46 and #54 have it only in their XMP
(`aux:LensModel`), which Photos doesn't read, so Photos shows "No lens information". #54 fixed new copies.

Survey on 2026-12-27 (`--lens-survey-download`): 1,523 of 2,611 copies in "Converted by RAW Merger" were read; the
other 1,088 are only in iCloud and weren't downloaded, to keep disk space free.

- 714 copies have no lens in EXIF, all Panasonic GX80.
- 688 of them still carry the lens name in XMP, all "LUMIX G 25/F1.7".
- 26 have no lens name anywhere. All were taken on 2024-11-24 at 25 mm.
- The originals of all 714 are gone (Recently Deleted was emptied), so the copies are the only source.

PhotoKit can't change a photo's file in place. Fixing a copy means making a new photo and deleting the old one.

## Decision

1. **Which copies:** only copies RAW Merger made: those in "Converted by RAW Merger" whose file carries the app's
   tag. Among them, only those with no EXIF LensModel but with `aux:LensModel` in their XMP.
2. **What changes:** the lens name from the copy's own XMP is written into EXIF LensModel, by rewriting the file's
   metadata. The pixels are not re-encoded. The new file goes into Photos as a new photo with the old copy's:
   - date, place, favourite and hidden flag;
   - albums, including the converted album;
   - title, caption and keywords (AppleScript, only when it has some).
3. **What is never guessed:** copies with no lens name anywhere (the 26) are left as they are. If the owner names the
   lens for them, for example "LUMIX G 25/F1.7" for the 25 mm photos of 2024-11-24, those get it. Otherwise they stay.
4. **What is skipped:**
   - a copy edited in Photos since it was made, because the edit can't be carried over to a new photo;
   - a copy in the Shared Library or the keep album.

   Each skipped copy is listed with the reason.
5. **Check before deleting:** each new photo must be present, hold the lens in EXIF, and match the old copy's date,
   place, favourite, hidden flag and albums (as in S5). Only old copies whose new photo passed are deleted.
6. **A trial first:** 3 copies. The owner looks at Info in Photos and confirms that the lens shows. Only then does the
   rest run, in one go.
7. **Deleting:** one macOS dialog for the old copies, as for any run (0017). They go to Recently Deleted, about 3.4 MB
   each, until it is emptied.
8. **Where:** a button in the Test Lab window (Window ▸ Test Lab), "Repair lens info…", with "Try 3" first. It is a
   one-off repair, not part of the gallery or the normal run.

## Rejected

| Option | Why not |
|---|---|
| Edit the copies in Photos (an adjustment) | An edit doesn't change the original file's EXIF, so Photos' Info still shows no lens |
| Re-render the copies | The RAWs are gone; re-encoding the HEIC would lose quality |
| Guess the lens from the focal length for every copy | A wrong lens is worse than none; the owner decides for the 26 |
| Leave them | Photos keeps saying "No lens information" for about 700 photos |

## Consequences

- About 690 new photos replace old ones. "Date added" becomes the repair day, as with any copy (RISKS.md).
- Needs about 2.4 GB free on the Mac while it runs (the new files), plus the same in Recently Deleted until emptied.
- The 1,088 copies not read yet are read during the repair. Any with only XMP lens info are included, and any with no
  lens name are listed with the 26.

## Conflict check

Read the vision (principle 3: keep what Photos knows), 0004 (pick, check, confirm), 0006 (Shared Library), 0015 (keep
album), 0016 (check place and hidden) and 0017 (one confirmation), and S5.

- **0004 item 1** ("only photos the owner picked in the app"): these copies are the app's own output, not originals.
  The owner starts the repair and confirms both the trial and the delete. This decision applies 0004's checks to them.

No other conflict.
