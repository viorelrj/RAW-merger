# Decisions

One file per decision (an ADR), from `0000-template.md`. Statuses: **Proposed** (in a PR), **Accepted** (the rule),
**Provisional** (the rule for now), **Superseded**, **Rejected**. Accepted decisions are never rewritten, only
superseded. See [0001](0001-decisions-live-in-the-repo.md).

| # | Decision | Status | Area |
|---|---|---|---|
| [0001](0001-decisions-live-in-the-repo.md) | Decisions live in the repo, merged by pull request | Accepted | process |
| [0002](0002-a-personal-mac-app-on-photokit.md) | A personal Mac app built on PhotoKit | Accepted | product, app |
| [0003](0003-replace-the-photo-to-drop-the-raw.md) | Drop the RAW by making a new photo and removing the original | Accepted | photos |
| [0004](0004-never-delete-blindly.md) | Never delete blindly: you pick, the copy is checked, you confirm | Accepted (item 1 changed by 0023) | safety |
| [0005](0005-apple-raw-render-as-heic-90.md) | Copies are Apple's RAW render, saved as HEIC quality 90 | Superseded by 0009 | photos |
| [0006](0006-shared-library-photos-are-skipped.md) | Shared Library photos are skipped | Accepted | photos, safety |
| [0007](0007-edited-photos-are-skipped-in-v1.md) | Edited photos are skipped in the first version | Superseded by 0011 | photos |
| [0008](0008-batches-survive-a-power-cut.md) | Batches survive a power cut: RAW backup on by default, resume or roll back | Accepted (item 1, the backup folder, replaced by 0011 item 5a) | safety |
| [0009](0009-apple-render-quality-is-a-setting.md) | Apple render as HEIC; quality is a setting, 90 by default | Accepted | photos, design |
| [0010](0010-prd-review-choices.md) | First-version flow choices from the PRD review | Superseded by 0011 | product, design, safety |
| [0011](0011-gallery-first-one-run.md) | Gallery first, one run at a time, nothing on screen that isn't needed | Accepted (item 2's 500-photo limit replaced by 0018, then 0021) | product, design |
| [0012](0012-cancel-a-run-and-prefetch-while-selecting.md) | Cancel a run from the Progress screen; fetch selected RAWs while you select | Accepted | product, design, safety |
| [0013](0013-share-from-photos-selects-in-the-gallery.md) | Share from Photos selects the photos in the gallery | Accepted | product, app, safety |
| [0014](0014-no-wait-before-the-second-check.md) | No wait before the second check | Superseded by 0017 | safety, product |
| [0015](0015-keep-album.md) | Photos in an album called RAW keep their RAW | Accepted | product, safety, design |
| [0016](0016-check-place-and-hidden.md) | The check also compares a copy's place and hidden flag | Accepted | safety, photos |
| [0017](0017-one-confirmation-per-run-no-wait.md) | One confirmation per run, and no wait before deleting | Accepted (item 1 changed by 0021: one per round) | product, safety |
| [0018](0018-a-run-is-as-big-as-the-mac-has-room-for.md) | A run is as big as this Mac has room for | Superseded by 0021 | product, design, safety |
| [0019](0019-repair-copies-missing-their-lens.md) | Repair copies that are missing their lens | Accepted | photos, safety |
| [0020](0020-test-versions-on-github.md) | Test versions are published on GitHub, with nothing private in them | Accepted | product, process |
| [0021](0021-a-run-keeps-going-until-every-photo-is-done.md) | A run keeps going until every selected photo is done | Accepted | product, design, safety |
| [0022](0022-stop-here.md) | Stop here ends a run early and deletes the originals done so far | Accepted | product, design, safety |
| [0023](0023-a-cleanup-command.md) | A cleanup command converts everything outside the keep album, after you confirm its summary | Accepted | product, safety, app |

Backfilled 2026-11-29 from the proof of concept (`docs/FINDINGS.md`, `docs/TEST-LOG.md`). 0002 to 0005 record what
the owner already decided during the PoC; 0006 and 0007 are proposals for the PRD review.

The PRD review (PR #12, 2026-11-30) accepted 0006 and 0007 and produced 0008 to 0010, superseding 0005.
