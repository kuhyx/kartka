# The `KeepReconciler` keeps the right `sources` installed

This page holds part of `DOCS-contracts-source-health.md`.
The split keeps each file small.
`lib/source_health/install/` holds the code.

## It installs what you need

- The app starts it on its first screen.
- Each new `publishId` of the `source health` feed starts it again.
- It installs each `keep` source of the `active profile`.
- It installs each source of a `library` entry, with any `verdict`.
- It asks you nothing first.
- It installs a `pkg` on the `Suwayomi` server, one job per `pkg`.
- Else it installs a `plugin` through the `plugin manager`.
- It runs two jobs at a time at most.
- The `InstalledExtensionLister` and `InstalledPluginLister` ports tell it what is in.
- It never reads the live source list: a slow server lists none.
- It never takes a source out.

## It skips a source you took out

- `UninstallMarks` gets a mark for each source you `uninstall` by hand.
- Sync shares those marks (`sourceHealth.userUninstalled`), since the desktops share one server.
- It skips a `pkg` with a mark, though a `library` entry needs it.
- When you install that `pkg` by hand, it drops its mark.
- The `extensions` screen can `uninstall` one row, or all rows but the ticked ones.
- The sheet has a tick on `MangaFire` and `Atsumaru` at the start.
- The app keeps no ticks.
- Its button shows the count of `library` entries that lose their source.

## It keeps a sole home (2026-12-07)

- Some `library` entries have no match on any other source.
- The last `AutoMigrator` run lists them in `migration.auto.misses`.
- It gives them `no title match on any source` or `only on its own source`.
- `soleHomeSources` gives the source of each such entry.
- The `KeepReconciler` installs such a source, though it has a mark.
- Without it, those entries would have no source to read from.
- The `library` stream adds each such source as `home:<id>`.
- So a new sole home starts a new run, like a new source.
- Each start checks the sole homes.
- It installs each lost one again.

## It finds the `pkg` of a cut source (2026-12-23)

- The feed drops each source in `rejectedIds`.
- Your `library` can still use such a source.
- So `unlistedSources` gets its `pkg` from the store.
- The app reads the store only when it lacks a source.
- When it cannot read the store, the next start makes a new try.
- A `Suwayomi` server has no such list.

## It keeps eight spares (2026-12-23)

- A site can block your device, as `MangaFire` does at home.
- Then the app reads the same `manga` on a spare.
- So the spare has to be there before the block.
- `standInsOf` picks the eight with the most `manga`.
- A spare holds at least 60 of 100 test books.
- It never picks one with a mark, or one in `rejectedIds`.
- The app leaves your `library` where it is.
- A spare can lack the `chapter` you want.
- Then the reader opens a close part and tells you.
- A new `installPlan` starts one more run on each device.

## It tests each new source

- A new source has to list in 60 seconds.
- Then `popular(1)` has to list a `manga` in 30 seconds.
- It leaves a source that fails the test in place.
- Its card shows `Installed — test failed: <reason>` below the button.
- When the install fails, the card shows `Auto-install failed: <reason>`.
- The log gets a `sources.autoinstall` line, with no `URL` `query`.
- On the next run, it tests that source again.

## It keeps each run on the device

- The `kv` key `sourceHealth.autoInstall` keeps the `run id` and the flags.
- It keeps the `source ids` of the `library` too.
- With no `run id`, it takes the last `probedAt`.
- A new `run id` starts a new run.
- A new source in the `library` starts one too.
- When it cannot read one side, it stores nothing.
- So the next start makes a new try.
- Some `library` entries have a source with no `pkg` or `plugin`.
- An `SY` built-in source has none, nor does a `removed` `extension`.
- Nothing can install those, so `Migrate to better sources` lists their entries.
- The `Sources` tab shows one line, like `Installed 5 sources, 1 failed its test`.
- The tab shows the `Migrate to better sources` button too.
- The `source_eval` tool does not install: it `refuses` the live server (4567).
- The first device that runs installs each source on the shared server.
