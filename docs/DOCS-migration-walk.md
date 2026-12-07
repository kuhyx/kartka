# Migration walk: auto pass, descriptions, previews

Additions to the walk described in `DOCS-contracts-source-health.md`
("Migration walk"), from audit 53c9b0fa item 4 (2026-11-21).

## Auto pass (4a)

`WalkAutoPass` (`lib/migration/walk/walk_auto.dart`) is the app bar's
auto-fix icon (spoken "Migrate every strong match"). From the current
entry on, one by one, it waits for the entry's final scores (never the
title-only partials) and migrates the entry to its best candidate when that
score is >= `strongMatch` (0.8, `lib/migration/same_manga.dart`, the bar the
match meter already shows as strong), exactly as a tap on the card does
(backup once, `migrateEntry`). It steps over entries already migrated. It
stops, leaving the walk on that entry, on:

- the first entry whose best candidate is weaker, or has none (manual review);
- a failed backup or migration;
- the end of the walk;
- the stop icon (the migration in flight is written first).

While it runs the app bar shows the auto-fix icon, the count of entries it
migrated and the stop icon; the other actions and the cards are disabled.
Leaving the screen stops it.

Limit: when the entry's own source returns no details, author and
description count as unknown and the best score is 0.775 (0.725 when its
chapter list fails too), so the pass leaves entries on dead sources for
manual review.

## Descriptions (4b)

Each candidate card shows its source's description (user content, at most
3 lines) when the finder fetched details for it (the `detailedHits` best
hits), the same text `SameManga` scored.

## Page previews (4c)

A card whose chapter list is known shows a page-previews icon (spoken
"Page previews"). A tap toggles `PagePreviews`
(`lib/migration/walk/page_previews.dart`): the first 3 pages of the
candidate's lowest-numbered chapter (`firstOf`; the last listed when none
is numbered), loaded on demand through `PageImageLoader` (the reader's
loader, so image headers apply). A page or page list that fails shows a
broken-image icon. Nothing is fetched until the icon is tapped.

## The `AutoMigrator` moves `manga` with no help

The `lib/migration/auto/` folder holds the code.
The `library` starts a run on its first load.
Each `update all` starts a run too, and a clock checks each hour.
The key `migration.auto.lastRun` holds the last run for a 6 hour gap.

- It takes each entry that `moveReason` names.
- It takes the entries with no installed `source` first.
- It tries the 5 best `sources` that have no `moveReason`.
- A dead `source` gives no facts, so the stored facts stand in.
- It asks `MangaDex` (a `TitleLookup`) for the other names of each entry.
- A dead `source` may have a `romaji` name, and the others an `English` one.
- `MangaDex` gives each name, the `authors` and the `description`.
- It takes a hit only when one of its names is the entry name.
- It reads two `romaji` forms of one name as the same name.
- So `Souji` meets `Soji`, and `Satou` meets `Sato`.
- Without them a dead entry gets `0.775` at best, below `strongMatch`.
- It keeps the hits at `strongMatch` (`0.8`) or more with `chapters`.
- For an entry with no `authors` and no `description`, it takes `titleOnlyMatch`.
- That bar (`0.775`) needs the same name and a close `chapter` count.
- With no hit at `strongMatch`, it takes the hits at `titleOnlyMatch`.
- It gives `0.9` to two names with the same big words.
- So `My Dead Husband` meets `Dead Husband`, but `Title 2` does not meet `Title`.
- Of those, it picks the one with the most `chapters`.
- On a tie, it picks the last `chapter` `upload`.
- It skips the run with no `health records`.
- It skips the run until each `provider` lists its `sources`.
- It skips the run when most entries look `not installed`.
- It writes one `exportBackup` before the first move.
- It logs each move as `migration.auto`, and that log stays on the phone.
- It logs each miss as `migration.auto`, with its cause.
- After the run, it writes one `migration.autofail`, and that log goes up.
- That `autoMissSummary` counts the failed entries by cause.
- The text lists each cause, and a cause with no entries shows 0.
- So the key stays the same, and the `board` keeps one `ticket`.
- Each `migration.autofail` has one fixed `stack` frame.
- So the text makes the key, not the screen.

## The `AutoMigrator` lists the weak hits for you

- Each run writes the entries it left to the key `migration.auto.misses`.
- It writes the key of each entry with its cause.
- You need to look at the cause `only weak matches`.
- You need to look at the cause `strong matches list no chapters` too.
- The `More` tab shows a `tile` with the count of those entries.
- With no such entry, the `More` tab shows no `tile`.
- The `tile` starts the walk on just those entries (`/more/migrate-review`).
- There, the cards show each score, `chapter` count and page.
- Each walk asks `MangaDex` for the other names, as the run does.
- Each walk reads the stored facts of a dead `source` too.
- A tap on a card moves the entry, as in each walk.
- An entry that moved gets a new key, so it leaves the list.

## Your search reads the own `source` too

- The walk leaves out the own `source` of each entry.
- Your search adds a lane for that `source`, at the end.
- It drops the entry from its hits.
- So you can move a `manga` to a new page on the same site.
