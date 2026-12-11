# This doc says why the server pin moved

The old pin made AllManga wait 20 seconds for each page list.
This doc sets the new pin.
The old lines in `DOCS-suwayomi.md` say the wrong thing about AllManga.
The old lines in `DOCS-error-reports.md` say the same wrong thing.
You can trust this doc more than the old lines.

## The old server cost us time

We ran the server `v2.4.2366` before.
It could not load the browser code that AllManga needs.
Each page list call then took 20 seconds and failed.
Kartka sent a note for `reader.open`.

## Only a test build has the fix

The fix has the name `#2357`.
The builds `v2.4.2372` and `v2.4.2373` do not have it.
Only test builds have it.

## We pin a test build now

We pin the build `v2.4.2512` now.
We get the build from the `Suwayomi-Server-preview` repo.
The file `deploy/suwayomi/lib/common.sh` has the tag and the sum.

On 2026-12-11 the live server gave AllManga its pages in 1.5 seconds.
Later calls took 0.65 seconds.
Each call gave 12 pages.
A plain build can take the pin when it has the fix.

## You can time it

You run the script `deploy/suwayomi/probe_pages.sh` to see the time.
The script asks for one page list and counts the time.
The script shows the time that it took.
The script gives an error code when no pages come back.
The script gives an error code when the call is too slow.
You set the limit with `MAX`, and the default limit is 10 seconds.

## A full disk stops the browser

A full disk at `/tmp` stops the browser.
Then each call waits 20 seconds.
You can check the disk with `df /tmp`.

## The app marks slow hosts

The set `PageListCache.knownBroken` has no names now.
The app keeps no mark for AllManga now.

A slow call marks the host for one hour.
A slow call takes 10 seconds or more.
Then the next opens fail at once.
A call in the background marks the host in the same way.
The button to try again asks the host once more.

## The check script knows the new start

The new build starts the browser part on the first call.
The file `deploy/suwayomi/lib/verify.sh` knows this.
