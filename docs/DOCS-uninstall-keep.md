# The app keeps your data after a wipe

A wipe of the app clears its data and the Android keys.
This doc lists what Kartka keeps, and where.
This doc has the last word on these points, not §16 of `DOCS-contracts-runtime.md`.

## The keep store holds the local files

- The app copies each local file to the `keep` store.
- On Android, that store has the path `/sdcard/Kartka`.
- The user must let the app see all files.
- Then a fresh install reads the copy back.

## The app keeps your sign-ins

- The app shares these keys with your other devices.
- It seals `tracking.mal.tokens`, `tracking.anilist.token` and
  `tracking.mangaupdates.session`, then shares them.
- So an install keeps each sign-in.
- §16 calls these keys local. You can trust this doc more than §16.

## The app keeps the passphrase

- The app also saves the sync passphrase in the `keep` store.
- The app puts the file `sync-passphrase.txt` in `/sdcard/Kartka`.
- A fresh install reads it back, so each sign-in works.
- You type the passphrase once, in More → Sync.
