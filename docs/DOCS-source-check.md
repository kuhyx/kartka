# The app checks the manga `sources` on the phone

You can find the code in `lib/source_health/eval/`.
Before 2026-12-29 a PC job did this once a week.
The PC stopped that job each week before it could end.
So the app showed an old list.

## The app picks the time

- Only the `Android` app does it: the web app cannot run an `extension`.
- `EvalStarter` checks the age of the list on the first screen.
- After that, it checks the age once in 6 hours.
- It starts a check when the last one is 7 days old.
- The button in the `Sources` tab starts one at once.
- A closed app does no work.
- `EvalGate` holds the check while a chapter is open.
- It also holds it while you tap or use some other app.
- `EvalState` saves each `source` when its check ends.
- So a closed app can do the rest later.

## The check has 8 steps

1. It takes the known `sources` and the new ones in the `Keiyoushi` list.
2. It skips each `source` on the `rejectedIds` list.
3. It loads an `extension` you do not have with the `trial` call.
4. It asks each `source` for 40 names from `assets/source_eval/titles.json`.
5. It drops a `source` that has 2 or less of the first 10 in full.
6. It loads 2 images from each of 6 chapters.
7. It checks 6 `extensions` at once, and sends each one call at a time.
8. `judgeSamples` gives the score, then `publishUpdate` writes one `patch`.

## The check keeps a good `source` safe

- It sends a call again when a pause broke it.
- It holds the check while the phone has no network.
- It drops a `source` for good only when 80 % of the calls worked.
- It drops a dead one only after two checks in a row.
- It skips an `extension` that broke the app 3 times.
- It needs the old list before it can start a check.
