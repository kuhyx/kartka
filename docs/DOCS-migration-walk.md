# The walk has a fast pass, text and page views

The walk has its own page: `DOCS-contracts-source-health.md`.

## The `WalkAutoPass` moves the strong hits

The `WalkAutoPass` (`lib/migration/walk/walk_auto.dart`) has an icon in the app bar.
The icon reads "Move each strong hit".
The pass starts at the current entry and takes the entries one by one.
It needs the last scores of the entry first.
It does not use the first scores, which come from the name only.
It moves the entry to its best hit at `strongMatch` or more.
The pass takes 0.8 as the `strongMatch` bar (`lib/migration/same_manga.dart`).
The match bar on the card draws that line as strong.
A tap on the card does the same thing (one backup, then `migrateEntry`).
The pass skips each entry that already moved.
The pass leaves the walk on an entry and stops when:


- The best hit is low, or the entry has no hit. You check it by hand.
- It fails to make the backup.
- It fails to move the entry.
- It hits the end of the walk.
- You tap the stop icon. The pass writes the move in flight first.

While the pass runs, the app bar shows the count of moved entries.
It shows the stop icon too.
The pass turns the other buttons and the cards off.
If you leave the screen, you stop the pass.

An entry may sit on a dead `source`, and that `source` gives no facts.
Then the entry has no `authors` and no `description`.
So it gives that entry 0.775 at best, or 0.725 if the chapter list fails too.
The pass leaves that entry for you to check.

## Each card shows the text of its hit

Each card shows the `description` of its hit, up to 3 lines.
The `source` of the hit wrote that text.
The card shows it when the search got facts for that hit.
The search gets facts for the `detailedHits` best hits.
`SameManga` scored the same text.

## A tap on a card shows page views

A card shows a page icon when it knows the chapter list.
The icon reads "Page views".
A tap on it opens `PagePreviews` (`lib/migration/walk/page_previews.dart`).
It shows the first 3 pages of the first chapter of the hit.
`firstOf` picks that chapter.
If no chapter has a count, it takes the last one in the list.
`PageImageLoader` loads the pages when you ask.
The reader loads pages the same way, with the same image tags.
A page that fails shows a cracked image icon.
A page list that fails shows that icon too.
The app loads nothing until you tap the icon.

## The `AutoMigrator` moves `manga` with no help

The `lib/migration/auto/` folder holds the code.
The `library` starts a run on its first load.
Each `update all` starts a run too, and a clock checks each hour.
The key `migration.auto.lastRun` holds the last run for a 6 hour gap.
A new `source` starts a run before that.

- It takes each entry that `moveReason` names.
- It takes the entries with no installed `source` first.
- It tries the 5 best `sources` that have no `moveReason`.
- Some entries have no `chapter` left on their own `source`.
- It tries the `cut` `sources` for those too (`AutoSearch`).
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
- After a fault, it writes one `migration.autofail`, and that log goes up.
- It counts `error`, `every search failed` and `no healthy source to search` as a fault.
- A run with only `no title match`, `only weak matches` or `no chapters` writes none.
- It logs those entries as `migration.auto` lines.
- The walk lists the weak ones for you.
- It counts an `isSearchOutage` error as no fault.
- It takes a lost net, a lost link, a slow call or a `rate limit`.
- It gives that entry the cause `network or server unreachable`.
- Then the next start runs it again.
- It ends each miss line with the first search error.
- So the phone log shows you why.
- That `autoMissSummary` counts the failed entries by cause.
- The text lists each cause, and a cause with no entries shows 0.
- So the key stays the same, and the `board` keeps one `ticket`.
- Each `migration.autofail` has one fixed `stack` frame.
- So the text makes the key, not the screen.

## The run leaves an entry on its own `source`

- Some entries have no match on any other `source`.
- With its own `source` installed, it gets the cause `only on its own source`.
- You can still read that entry, so the run counts no miss.
- The `migration.autofail` text leaves it out.
- The run line in the log counts it on its own (`only on their own source`).
- The `KeepReconciler` keeps that `source` installed (`soleHomeSources`).
- It keeps that `source` after you `uninstall` it by hand, too.
- It does the same for a dead `source` with `no title match on any source`.
