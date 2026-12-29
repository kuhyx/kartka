# In-app extensions (Android, contracts-runtime §18)

Kuhy's decision (2026-11-21, todo ff807202): the phone app is
self-sufficient. It installs and runs Keiyoushi (Tachiyomi) extensions
itself and never talks to a Suwayomi server. The desktop is a web build,
which cannot load APKs, so it keeps Suwayomi on its own machine
(`docs/DOCS-suwayomi.md`).

## Who decides which part runs

`suwayomiFeature` (`lib/sources/suwayomi/suwayomi_feature.dart`) checks
`KartkaPlatform.extensions`:

- **Android** (`ChannelExtensionRuntime`): `buildDeviceExtFeature`. The
  Suwayomi server URL setting is neither read nor contacted, and it no
  longer syncs (`settings_catalog.dart`), so the desktop's URL stays there.
- **Web** (null): `buildSuwayomiFeature`, as before.

Both register under feature id `source-suwayomi` and use the same source
ids `suwayomi:<Tachiyomi id>` and the same Tachiyomi manga and chapter
URLs. Library entries, history, tracking and `.tachibk` imports therefore
move between phone and desktop unchanged.

## Pieces

| Layer | Where | Does |
|---|---|---|
| Kotlin host API | `android/app/src/main/kotlin/eu/kanade/tachiyomi/` | Mihon's `source-api` + network (Apache-2.0, see `NOTICE`), KDoc stripped; what extension-lib 1.4-1.6 APKs link against |
| Loader | `.../com/kuhy/kartka/ext/ExtLoader.kt` | APK -> `filesDir/exts/<pkg>.ext`, read-only, `DelegateLastClassLoader`; refuses non-extensions, lib outside 1.4-1.6, and any signer but the trusted key |
| Injekt | `ExtHost.kt` | registers `Application`, `Context`, `NetworkHelper`, `Json`, `ProtoBuf` |
| Crash guard | `ExtCrashGuard.kt` | keeps the app up when an extension breaks in its own thread |
| Channel | `ExtChannel.kt`, `kartka/ext` | calls below, off the main thread; errors become `ext_error` |
| Dart seam | `lib/platform/extension_runtime.dart` | `ExtensionRuntime.invoke` / `image`; fake in `lib/platform/memory/` |
| Store | `lib/sources/device_ext/device_ext_api.dart` | Keiyoushi `index.pb` + APK download over `KartkaHttp`; implements the Install / Keep / auto-update ports and the extensions screen's `ExtensionCatalog` |
| Sources | `device_ext_source.dart`, `device_ext_feature.dart` | `MangaSource` per loaded source; provider re-lists after every change |

## Channel calls

| Method | Args | Result |
|---|---|---|
| `init` | `userAgent`, `trusted` (cert SHA-256 list) | `{installed: [ext], failed: {pkg: message}}`; loads every saved APK |
| `installed` | none | same as `init` |
| `install` | `apk` (bytes) | `ext` |
| `uninstall` | `pkg` | bool |
| `trial` | `apk` (bytes) | `ext`; loaded from the cache folder, never listed as installed (the source check) |
| `endTrial` | `pkg` | bool; drops the trial and its file |
| `popular` / `latest` | `id`, `page` | `{mangas: [manga], hasNextPage}` |
| `search` | `id`, `page`, `query` | same; the source's default filters |
| `details` | `id`, `url`, `title?` | `manga` (`getMangaUpdate`, details only) |
| `chapters` | `id`, `url` | `[chapter]` (`getMangaUpdate`, chapters only) |
| `pages` | `id`, `url`, `manga?` | `[{index, url, imageUrl?}]` |
| `image` | `id`, `index`, `url`, `imageUrl?` | bytes, fetched with `HttpSource.getImage` |
| `cancelBackground` | none | count; cancels every call sent with `background: true` |

The app sends the manga url as `manga`.
AllManga needs the manga to find a chapter.
The host keeps the last chapter lists.
The extension gets the chapter from that list.

The app leaves `.swf` chapters out of the list.
The app opens the next chapter instead.

The host sends 6.1 as 6.0999999.
The app turns that back into 6.1.

Downloads run inside `runAsBackground`, so each of their calls carries
`background: true`. A shown page that starts loading sends
`cancelBackground`; each cancelled call fails with code `cancelled`
(`ExtensionCallCancelled`), and the download engine runs it again after
the shown page is in, without spending a retry. Downloads in flight made
an open's page list and page 1 take about 1 s each instead of 0.2 s
(64f0bd6f).

The background mark also marks calls for the limit of an extension.
The extension sets that limit with `rateLimit(permits, period)`.
The `limiter` of Keiyoushi lets 2 calls in each sec on MangaFire.
`ExtChannel` puts `BackgroundMark` in the `coroutine` `context` of a `background: true` call.
Kartka tags the OkHttp call with that mark in `Call.await`.
Then `execute()` reads a `thread-local` on the thread of the `coroutine`.
`RateWindow` sits in `RateLimitInterceptor` and gates each background call by two rules.
Rule one: the window holds less than `permits - 1` calls.
With `permits = 1`, the window must hold none.
Rule two: the window saw no shown call in the last 2 `periods`.
So no download takes a slot while you open or turn pages.
A shown page counts only the shown calls in `permits`.
It skips the entry of a download.
So an open sends the page list and page 1 at once.
It does this just after a download too.
The price: a tap right after a download makes one `period` hold `permits + 1` calls.
A shown page that waits also beats the background calls that wait.
The `look-ahead` of the reader loads the images of other pages.
It also loads the chapter list and the page list of the next chapter.
The Dart side marks it with `runAsAhead` (`ahead: true`).
The Kotlin side marks it with `AheadMark`.
The app never stops it.
`Tier.Ahead` takes the limit like a shown call does.
It lets a shown call that waits go first.
A shown call skips its window entries.
So the window holds `permits + 1` entries in all.
Before this, a chapter that you left kept its `look-ahead` calls in the `limiter`.
The next open then sent page 1 after them.
On the Pixel, each of opens 4 and 5 took 1.4-1.6 sec.
With 10 sec between opens, each open took 0.65-0.75 sec.
`RateWindowTest` checks the rule with a fake clock and no Android `runtime`.
The gate step `gate-android-unit` runs it.
This pace gives in-app extensions a rule and no more.
The app treats a call that skips these hooks as a shown call.
Such a call makes a slow open that the live run shows.

New `Keiyoushi` builds bring their own `rateLimit`, so a gate holds `downloads`:

- A new `MangaFire` build (1.6.38 and up) brings its own `rateLimit`.
- So `RateWindow` does not see their calls.
- `Pace` keeps one `PaceGate` per `source` in front of that `limiter`.
- `ExtChannel` puts the gate and the tier in the `coroutine` `context`.
- An `EventListener.Factory` on the shared `client` picks them up at `newCall`.
- An `interceptor` holds a `download` or a `look-ahead` call at the gate.
- A shown page sends its call at once.
- The gate lets a `download` pass below `permits - 1` calls in the `window`.
- A `look-ahead` call has the same rule.
- The `download` waits 6 `periods` past the last shown or `look-ahead` call.
- No such call holds up a shown page in the `limiter`.
- A shown call still takes the first place.
- The gate keeps the `limit` as it is.
- `R8` hides the `limit`, so the gate learns it.
- The `listener` takes the time of each call in the `limiter`.
- A long wait there shows the `limit` to the gate.
- `kartka_pace` keeps the learned `limit` per `source`.
- With no learned `limit` the gate holds no call.
- `cancelBackground` and `touch` start the calm time too (`Pace.touchAll`).
- The app sends `touch` on each touch, 2 times a second at most.
- `Flights` keeps a manga's list for 60 `s`, and a later call takes it.
- The `KartkaPace` tag marks each learned `limit` in the log.
- The app logs a shown page that had to wait 300 `ms` or more.
- `PaceGateTest` tests the gate with a fake clock in `gate-android-unit`.

`ext` = `{pkg, name, versionName, versionCode, nsfw, sources: [{id, name,
lang, supportsLatest, baseUrl}]}`. Source ids are strings: they exceed
2^53. `manga` = `{url, title, thumbnailUrl, author, artist, description,
genre, status}` (Tachiyomi status codes = `MangaStatus` order). `chapter`
= `{url, name, number, dateUpload, scanlator}`.

## Images

Covers and pages are `kartka-ext://source/<id>?i=<index>&u=<page url>&img=<image url>`
(`extImageUrl`). `PageImageLoader` sends them to `ExtensionRuntime.image`,
so the bytes come through the extension's own OkHttp client, with its
headers and interceptors (MangaFire descrambles images there). A loader
with no runtime (web) rejects the scheme.

The desktop app can send a `coverUrl` that the phone can't load.
So `CoverFinder` asks the source of the manga for a new link.
If the source has no link, it asks `MangaDex` for the same name.
`TitleLookup` checks all the names of a manga.
It also checks the name in the link of the manga.
Then it asks each other `MangaSource` for the same name.
It does not ask a source that blocks the phone again for 30 min.
It keeps the link from the source in `library.cover.<key>`.
The app does not sync that key.
`CoverBackfill` loads these at launch.
If all of this fails, `CachedCover` draws the name.

## Store and trust

- Index: `https://github.com/keiyoushi/extensions/raw/repo/index.pb`, a
  gzipped protobuf (Mihon `NetworkExtensionStore`: field 101 list,
  extension fields 1 name, 2 package, 3 `{1 apkUrl, 2 iconUrl}`, 4 lib,
  5 versionCode, 6 versionName, 7 content warning, 8 sources
  `{1 id, 2 name, 3 lang}`). Read by `parseKeiyoushiIndex`. The legacy
  `index.min.json` lists only "update your app" stubs.
- Trust: the Kotlin loader takes the certificate SHA-256 list from Dart
  (`keiyoushiSigningKey`, from Keiyoushi's `repo.json`). An APK signed by
  anything else is refused before any of its code loads.
- Installed APKs stay in app-private storage. `adb install -r` keeps them;
  a `pm clear` would lose them (never done, see CLAUDE.md).

## Limits (known, 2026-11-21)

- The app brings `app.cash.quickjs` for the extensions.
  Some of them need it to run the code of a site.
  The plugins use their own copy, `flutter_js`.
  The app does not bring `JavaScriptEngine`.
  No extension calls it.
- The host client mirrors Mihon's interceptor layout, because Keiyoushi's
  lib checks it by class name: `UncaughtExceptionInterceptor`,
  `UserAgentInterceptor`, `CloudflareInterceptor`; no `BrotliInterceptor`.
  It also calls `okhttp3.zstd.Zstd` (`okhttp-zstd`).
- `details` and `chapters` for one manga share one `getMangaUpdate` call
  (`ExtChannel.update`); extensions refuse two at once.
- Release builds: `scripts/check_ext_api_open.py` (build step `extapi`)
  fails when R8 made a host-API class or method final.
- No Cloudflare WebView solver: `CloudflareInterceptor` turns a challenge
  page into a clear error. Cookies are shared with
  the WebView cookie store, so a challenge solved in kartka's in-app
  WebView ("Open in WebView") applies to the extensions too.
- `Cloudflare` can also block your network.
  Then the app shows `<host> blocks this network (Cloudflare)`.
  The manga screen then shows the name of the site.
  From there you can move the manga to a new source.
  `atsu.moe` blocks the app by its name.
  You can not fix this in the `WebView`.
  The app does not try to get past a block.
  On 2026-12-22, `mangafire.to` blocks the home network.
  The app then reads the same chapter from a new source.
  `StandInReader` does this.
  The app keeps your place on the old source.
- `NetworkHelper` sends kartka's honest User-Agent by default (CLAUDE.md).
  Extensions that set their own header keep it.
- Search uses the source's default filters. The type filters the Suwayomi
  part offers are not wired yet.
- Release builds: `android/app/proguard-rules.pro` keeps the public API of
  every library extensions call into. R8 cannot see those calls. Without
  the rules a release APK loads the extension and then fails with
  `NoSuchMethodError`.
