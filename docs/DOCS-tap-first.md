# This doc says how a tapped chapter goes first

`runAsShown` marks the page list call of a tapped chapter.
The Suwayomi client sends that call at once, past its 3 slots.
A cold start's queue of other calls put 20 sec on a `reader.open`.

Some code gets a page list for you before you tap.
That code (`ChapterWarmer`, `PageWarmSlot`) has no tier.
Its call then takes its turn in those 3 slots.
Slow chapter list calls held those slots first.
A tap on that chapter took the same call and its wait (`4737fcec`).
`PageListCache` now runs each call with a `Lift` (`runLiftable`).
A shown open that takes such a call lifts it.
The call then skips the slots and goes at once.
`KartkaChapterId` reads the server's own data, so it skips the slots too.
A `MangaFire` page list takes 0.1 sec on the server.
The server lets 2 calls a second through for each source.
So the next call in a row took 0.87 sec on 2026-12-18.

Kartka now holds back its downloads.
This note beats the old line that says it does not.

`RateWindow` lets a download in only when a slot is free.
It keeps one slot free for a shown page.
It also waits 2 windows after a shown page asks for a call.
A shown page's calls skip the download entries.
One free slot gave the tap no room.
A row with no kept page list needs 2 calls in a row.
A download took the last slot just before the tap.
The next call then took 1.2-1.8 sec.

The manga screen also loads the page lists of unread chapters.
It does this before you tap a row.
`PageWarmSlot` runs this work as background work for 20 rows at most.
It keeps each list for 10 min.
A shown page stops it for 3 sec, up to 6 times.
The cap does not count rows that you downloaded.
A tapped row then loads only page 1.
Downloads give this work up to 40 sec.
Without that wait, 3 downloads got to row 9 of 20 in 40 sec.
Rows 805-803 then took 1.1-1.6 sec to load with no list kept.

The code now also gets page 1 of those 20 rows (`0e89adae`).
It does this before you tap a row.
`MangaPill` took 1.5 sec to send an image on 2026-12-29.
The old code got page 1 of just one chapter.
You read that one, go back and tap the top one.
Page 1 then took 1.5 sec to show.
`PageImageWarmer` gets these images as background work.
A shown page can stop that work, so a tap never waits on it.
The tap sends its own call.
The pages you read do not push these images out.
The code got page 1 of just 4 rows at first.
Row 8 then took 1.5 sec.

You scroll past those 20 rows and tap one.
Row 33 then took 1.6 sec, as no code got its page 1.
`RowsSeen` now tells `PageWarmSlot` which rows you see when the list stops.
The code gets page 1 of those rows next.
It then gets the rest of the first 20 rows.
You scroll on, and the code drops the rows you left.
`PageImageWarmer` keeps 40 images, so both sets fit.

A grid sends its art as `look-ahead` calls.
Build 685 still hit a 41 sec wait.
`CoverCache` sends each art call as `look-ahead`.
A shown page goes first and skips their entries in the `limiter`.
You leave the `reader`, and the art call still runs.
It sends `keep` for that.

Two taps in a row took 1.4-1.6 sec, with 1.5 sec between them.
The left chapter's images and list held the limiter before page 1.
The code now marks them `Tier.Ahead` (`runAsAhead`).
A shown page goes before them and skips their entries.

You need 2 calls to open a chapter.
The first call gets the page list, and the next one gets page 1.
`MangaFire` lets 2 calls a second through.
`AutoMigrator` sent 1 call a second, right up to the tap.
Page 1 then took up to 1 sec more (`0e89adae`).
`UserQuiet` now holds that work back.
It holds the `ChapterBackfill` work back too.
It lets a call go 10 sec after your last touch.
It holds a call for 60 sec at most.
It takes an app start as a touch.
It lets 1 call go at a time.

Three more kinds of work took those 2 calls (`d4a6f1c5`).
`UpdateRunner` sent 1 call a second.
The feed got a page list and 3 images for 3 manga.
The sheet got 3 images of 1 chapter while you tapped the next one.
A test with the phone's limits put 1.2-2.4 sec on the open.
`UserQuiet.idle` now holds this work for 5 sec after a touch.
It holds a call for 15 sec at most.
The tap that starts a run does not hold that run.
`UserQuiet.turn` puts 1.1 sec between 2 such calls to 1 source.
`PaceGate` holds a call that comes too soon.
It then lets that call go just as you tap.
The feed now gets page lists only.
The sheet gets page 1 at once and the next images later.

You leave the `MigrationWalkScreen`, then tap a chapter (`d4a6f1c5`).
That screen reads your manga's own source too.
`MangaFire` sends 200 chapters a call, so 495 take 3 calls.
The screen also reads the next manga.
The old code sent them all as `Shown` calls.
A test with the phone's limits took up to 3.9 sec to open.
`UserQuiet.turn` now holds each of these calls.
It sends each call as `look-ahead`.
`MigrationWalkController.leave` stops the rest as you go back.
It sends `cancelAhead` for a list that is still on its way.
