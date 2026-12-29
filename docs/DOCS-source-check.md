# The app checks the manga `sources` on the phone

You can find the code in `lib/source_health/eval/`.
Before 2026-12-29 a PC job did this once a week.
The PC stopped that job each week before it could end.
So the app showed an old list.

## The app picks the time

- Only the `Android` app does it: the web app cannot run an `extension`.
- `Android` starts a job once a day (`SourceCheckJob.kt`).
- The phone must charge and have a network.
- The job needs no screen, so you can close the app.
- The job starts a check when the last one is 7 days old.
- `Android` stops a job after 10 minutes or more.
- The next job then does the rest.
- `EvalState` saves each `source` when its check ends.
- The app sets up the job when you open it.
- The button in the `Sources` tab starts a check at once.
- You must keep the app open for that check.
- `EvalGate` holds a check while a chapter is open or you tap.

## The app has one `engine`

- `AppEngine.kt` keeps one `FlutterEngine` for the job and the screen.
- The app keeps its data in RAM, so two would lose data.
- The job starts the app with `--job`: then it draws no screen.
- When you open the app, the screen gets the same `engine`.
- The `engine` stops when the job and the screen end.

## The check has 8 steps

1. It takes the known `sources` and the new ones in the `Keiyoushi` list.
2. It skips each `source` on the `rejectedIds` list.
3. It loads an `extension` you do not have with the `trial` call.
4. It asks each `source` for 40 names from `assets/source_eval/titles.json`.
5. It drops a `source` that has 2 or less of the first 10 in full.
6. It loads 2 images from each of 6 chapters.
7. It checks 12 `extensions` at once, and sends each one call at a time.
8. `judgeSamples` gives the score, then `publishUpdate` writes one `patch`.

## The check keeps a good `source` safe

- It sends a call again when a pause broke it.
- It holds the check while the phone has no network.
- It drops a `source` for good only when 80 % of the calls worked.
- It drops a dead one only after two checks in a row.
- An `extension` can crash the app, and then 12 were at work.
- The next check runs those 12 last, one at a time.
- It skips an `extension` that broke the app twice.
- It needs the old list before it can start a check.
