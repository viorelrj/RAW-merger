# Keep-JPEG test log

Batch: album "RAW-merger Test", 265 pairs (2021-08 to 2025-02). 11 edited pairs are skipped, so 254 are processed.
RAW bytes in the processed pairs: 3.54 GB.

| When (UTC) | Step | iCloud Photos usage |
|---|---|---|
| 2026-11-29 11:44 | Baseline, before anything | 645.7 GB |
| 2026-11-29 11:44 | Step 1: 254 JPEG-only copies via PhotoKit, identical bytes | see below |

**Result of step 1 (verified):** within minutes, every one of the 254 copies had the RAW re-attached
(`.photo` + `.alternatePhoto`), with the original filename. 18 already had it at creation time.

**Probe, 2026-11-29 ~12:00 UTC** (one pair per variant, checked after 60 s):

| Variant | Bytes | Filename | RAW re-attached? |
|---|---|---|---|
| name | identical | renamed (`RM_`) | **yes**, and the filename was reverted to the original |
| bytes | +1 XMP tag, lossless | same | no |
| both | +1 XMP tag, lossless | renamed | no |

Conclusion: Photos links a new asset to an existing one by **file content (hash/fingerprint)**, not by name.
A lossless metadata change is enough to break the link. Still to confirm after iCloud sync.

| When (UTC) | Step | Result |
|---|---|---|
| 2026-11-29 ~12:00 | Cleanup: deleted the 254 identical-byte copies (incl. "name" probe) | all 253 checked originals still have their RAW |
| 2026-11-29 ~12:05 | Step 1 redo: 252 copies with lossless XMP tag (+2 kept probe copies) = 254 | 254 JPEG-only, 0.83 GB |
| 2026-11-29 ~12:12 | Re-check after 5 min | 0 of 254 got the RAW back |

Expected after step 2 + emptying those items from Recently Deleted: about 645.7 + 0.83 - 4.37 ≈ 642.2 GB (a drop of ~3.5 GB).
| 2026-11-29 13:40 | Step 2: Viorel deleted the 254 originals and emptied them from Recently Deleted | |
| 2026-11-29 13:42 | iCloud Photos usage | **642.4 GB** (was 645.7 GB, down 3.3 GB; expected ~3.5 GB) |
| 2026-11-29 13:45 | Per-photo verify | 254/254 copies present, JPEG-only, same date and favorite, in test album; originals no longer in library |
| 2026-11-30 14:13 | One-day re-check (`--lab-verify`, read-only) | 252/254 copies present, JPEG-only, same date and favorite. 0 RAWs came back. The other 2 are no longer under the copy's ID, but a single-file HEIC with the same capture time exists for each (1.9 and 2.2 MB, vs 4.0 and 4.5 MB for the tagged copies), so they were replaced, not re-paired. No original is back in the library. |

## Conversion profile, 2026-12-27

10 random photos with a RAW (8 Panasonic GX80 RW2, 2 iPhone 13 Pro ProRAW DNG), measured with `--profile-read` and
`--profile-write`. Originals were not deleted; the 10 copies were added to the library (album "Converted by RAW
Merger"). Raw numbers: `reports/profile-read.txt`, `reports/profile-write.txt`.

| Step, per photo | Average | Range |
|---|---|---|
| Download the RAW from iCloud (none of the 10 was on the Mac) | 1.42 s | 0.90–2.94 s (about 15 MB/s) |
| Render: decode + develop + HEIC encode | 0.58 s | 0.39–0.92 s (encode is most of it) |
| Same renders, three at a time | 0.25 s | — |
| Add the copy to Photos, one change each | 0.22 s | 0.16–0.41 s |
| Add the copy to Photos, five in one change | 0.14 s | — |
| Check the copy | 0.01 s | — |

### Parallel downloads, 2026-12-27

20 more random RAWs that were not on the Mac (none of the 10 above), downloaded with `--profile-parallel`; no copies,
nothing deleted.

| At once | Photos | Total speed | Per photo |
|---|---|---|---|
| 1 | 4 | 17 MB/s | 1.13 s |
| 2 | 4 | 28 MB/s | 0.84 s |
| 4 | 4 | 49 MB/s | 0.44 s |
| 8 | 8 | 45 MB/s | 0.44 s |

Small samples, one evening's network. Total speed grows to about 4 downloads at once, then stays flat.

### Parallel downloads on 50 more RAWs, 2026-12-27

50 random RAWs not on the Mac (none used before), `--profile-parallel-50`, downloads only.

| At once | Photos | Total speed | Per photo |
|---|---|---|---|
| 1 | 6 | 17 MB/s | 1.17 s |
| 2 | 6 | 22 MB/s | 1.00 s |
| 3 | 6 | 41 MB/s | 0.48 s |
| 4 | 8 | 40 MB/s | 0.54 s |
| 6 | 12 | 44 MB/s | 0.45 s |
| 8 | 12 | 35 MB/s | 0.59 s |

The gain levels off at 3–4 at once; 6 is within noise of 4, and 8 is slower. The app downloads 4 at once.

### Up to 50 downloads at once, 2026-12-27

94 more random RAWs not on the Mac (1.9 GB), `--profile-parallel-rounds 4x12,16x32,50x50`, downloads only, no failures.

| At once | Photos | Total speed | Per photo |
|---|---|---|---|
| 4 | 12 | 39 MB/s | 0.50 s |
| 16 | 32 | 47 MB/s | 0.42 s |
| 50 | 50 | 46 MB/s | 0.45 s |

Past 4 at once, more downloads add about 15–20% at most: the connection (about 45 MB/s here) is the limit.

## Lens repair trial (0019), 2026-12-27

The owner ran the lens repair from the Test Lab (Try 3) and confirmed that Photos' Info now shows the lens on the
repaired copies. **[verified]** in Photos, not only in the file.

## Free space during a long run, 2026-12-27

2,261 photos in one run, 4 downloads at once, sampled every minute without touching the run. None were skipped.

| | |
|---|---|
| Time | 95 minutes sampled, about 28 photos a minute |
| RAWs downloaded | 44.3 GB |
| Copies added | 5.7 GB (about 2.5 MB each) |
| Space really free | between 11.9 and 16 GB |
| Counting what macOS says it can clear | from 27.9 GB down to 23.2 GB |

The downloaded RAWs didn't pile up on the Mac. Not measured: what happens below about 12 GB really free, and what
emptying Recently Deleted gives back.

## Freezes, 2026-12-29

`--freeze-check` before and after moving Photos lookups and journal writes off the main thread. Debug build, 10,000
made-up photos, the in-memory library waiting as long as Photos does. A run of 400 photos before, 200 after, each in a
journal of 10,000. The first measurement used lower lookup times than the ones below, so it flatters the old code.

| Longest time the window didn't answer | Before | After |
|---|---|---|
| Scrolling the gallery | 0.42 s | 0.06 s |
| Scrolling with every photo selected | 0.68 s | 0.13 s |
| Converting, checking and the delete step | 14.3 s | 0.03 s |
| Undo | 0.55 s | 0.12 s |
| Next-day check | 1.5 s | 0.02 s |

On the real library, read-only (`--freeze-check-library`): opening went from 0.73 s to 0.11 s, scrolling from 0.73 s to
0.11 s.

What one lookup in Photos takes on the real library, two measurements: the check 10–17 ms, edits 5–8 ms, the keep album
10–14 ms, whether a copy has a RAW 5–6 ms, looking for a copy after a crash 0.16–0.2 s. So the checks at the end of a
run of 2,842 photos held the window for about 40 to 70 s, twice. That is calculated, not measured on a real run.
