# S5. Check the copies

- **Requirement:** Accepted (0011) · **Build:** Partly (#4 written, not yet built or run on the Mac, #63)
- **Rests on:** 0004, 0011, 0016, 0017, 0021
- **Screens:** M6 Progress

**When** the copies are made, **I want** proof they are right before anything is deleted, **so that** I never lose a photo.

**Steps:** M6 Convert done → Check runs by itself → Delete originals.

## Acceptance criteria

1. Each copy is checked: present, no RAW attached, same date (±1 s), place (within 10 m, or none for both), hidden flag, favourite and albums as its original (0016).
2. Each copy is checked when it's made, and all copies again right after the last one is made, with no wait (0017).
3. Only originals whose copy passed both checks are offered for deletion; the rest are counted as skipped with their originals kept.
4. An original edited in Photos after its copy was made is not offered for deletion. It is counted as skipped, and both photos stay (0021).
