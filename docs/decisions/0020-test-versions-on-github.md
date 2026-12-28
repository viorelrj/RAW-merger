# 0020. Test versions are published on GitHub, with nothing private in them

- **Status:** Accepted · 2026-12-27
- **Area:** product, process
- **Supersedes:** — (narrows the vision's "Other users" line)

## Context

The repository is public. The owner asked for a downloadable version, and is fine with things being public as long as
nothing private is in them. The Mac's Apple Development certificate puts the owner's full name and Apple ID email in
the signature of every app signed with it.

## Decision

1. A version can be published as a DMG on GitHub Releases. The first is 0.1, marked as a pre-release: not stable yet.
2. A published app is signed ad hoc (no certificate). Nothing in the DMG names the owner beyond the GitHub username,
   and it is searched for personal details before publishing.
3. The app stays one person's tool. Publishing it doesn't add features or support for other users.
4. The release notes say that the app deletes originals, and what hasn't been tested.

## Rejected

| Option | Why not |
|---|---|
| Sign with the Apple Development certificate | Publishes the owner's name and email |
| Developer ID and notarization | Needs the paid Apple Developer Program, and the owner's name still shows |

## Consequences

macOS blocks the first open until it is allowed in System Settings, and will probably ask for Photos access again after
each update. The version is set in `project.yml`, the same for the app and the Share extension.

## Conflict check

Read the vision, 0002 and 0004. The vision listed other users as out of scope; its line now says what stays out. 0002
(a personal app, not on the App Store) is kept.
