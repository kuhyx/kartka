# CLAUDE.md — kartka

Private manga reader (Flutter 3.50.3 via fvm; Android + web). Read
`docs/DOCS-spec.md` (goal, structure, boundaries) and `docs/DOCS-contracts.md` (the
interfaces every part codes against) before changing anything shared.

The **desktop app is the web build** in a Chrome `--app` window, served by
the local wrapper in `desktop/` (a separate pure-Dart package). Do not add
`linux/`: `flutter create --platforms linux` silently restores the GTK
embedder, which manages ~20 fps at 4K.

## Commands

- run: `./run.sh` (desktop; `./run.sh android` builds, `adb install -r`s and launches)
- test: `scripts/test_all.sh` (whole suite as one `fvm flutter test`: 45 s warm, 53 s in a
  cold tree. The board's wrapper compiles all files at once and runs four flutters side by
  side, as `# buildlock: one-compile` in `dart_test.yaml` asks).
  Inside `capped.sh` (60 s, 2-4G, 10-20 % CPU) the suite does not fit one call, so a bare
  `scripts/test_all.sh` is resumable: each call runs the next 1-2 shards, keeps a cursor in
  `build/test_all.cursor`, exits 0 while green and prints `suite complete` after the last
  (6 calls of 26-48 s measured at 2G / 10 %)
- nightly: `scripts/nightly.sh`
- test-changed: `scripts/test_changed.sh`
- lint: n/a: dropped (kuhy, 2026-11-27)
- coverage: `flutter test --coverage --reporter=failures-only`
- coverage-gaps: `coverage-gaps coverage/lcov.info`
- build-android: `scripts/build_android.sh [release|profile] [step]` (arm64 APK in `build/app/outputs/flutter-apk/`)
- deploy: `scripts/deploy.sh`
  (pulls ~/src/kartka, installs on the Pixel + desktop, health-checks; `--verify-only` checks only)
- check every manga on the phone: `tools/phone/check_all_manga.sh` (~25 min for 700;
  the app opens each one with the reader's own code, `lib/open_check/`, and the script
  lists those that fail, by cause; `--failed` checks only these again, `--newest` each
  manga's last chapter)
- the library without the app or the phone's screen: `fvm dart run tools/library/kartka_library.dart
  list|remove|restore` (writes to the account's sync database; every device follows at its next
  poll). Never tap, type in or open the app on kuhy's phone to change his data

Android builds under the 60 s cap: prefix each call with
`CAP_MEM=4G CAP_CPU_PCT=20 ~/.claude/scripts/capped.sh`. Cold tree: run the
steps `config`, `kernel`, `snapshot`, `aot`, `kotlin`, `java`, `r8` (release only), `apk`, one call
each (`kernel` takes 44 to 59 s, `r8` 57 s when native code, a library or a keep rule changed,
the others < 40 s). Warm tree (only lib/ changed): `apk` alone (~36 s).

Inner loop: `~/.claude/scripts/capped.sh fvm flutter test <changed paths>`.
A whole-suite run under `capped.sh` can be SIGTERMed by the shared memory
ceiling (the runner still prints errors); `scripts/coverage.sh` runs one
test directory at a time for that reason. Wrapper package:
`cd desktop && fvm dart test` / `fvm dart analyze --fatal-infos`.

Gate (each call < 60 s): commit, then `scripts/check_gate_stamp.sh step <id>`
for each id of `... full --list`; the last one stamps HEAD. `steps -j 1` in the
background runs them all (side by side they share one CPU budget and each
compiles cold: killed at 60 s). Skipped as already passed: a step whose `.gate-inputs`
files are unchanged, a test file whose own code is (`test_receipts.py`;
`KARTKA_TEST_ALL=1` runs all; the nightly run uses plain `flutter test`, so it runs all). Test shards:
`scripts/test_shards.txt` (19 shards, every test file in one;
`check_test_shards.sh`). Every gate call runs at <= 4G / 20 % CPU (capped.sh's
ceiling) and < 45 s: `test_bundle.py` compiles a shard as one file (not when `CI` is set);
shards use `flutter test -j 2` (peak ~1.9 GiB; the default
4 workers OOM at 4G). `check_shard_limits.sh` guards both; rebalance by time.

## Layout

- `lib/core/` pure Dart: models (§1, §8), `MangaSource`, `SourceProvider`,
  repository interfaces. Models are immutable, compare instants by moment,
  and write UTC ISO-8601.
- `lib/platform/` the seam (§7, §11). `createPlatform()` picks `io/`
  (Android) or `web/` (desktop) by conditional import. `memory/` holds the
  in-memory fakes every part's tests use (`memoryPlatform()`,
  `FakeKartkaHttp`).
- `lib/app/` registry (`kartkaFeatureFactories`, append-only), shell
  (Library / Updates / Browse / Sources / More), routes, `KartkaScope`.
- `desktop/` the wrapper: static build, `/proxy`, `/files`, `/secrets`,
  `/oauth`, on `127.0.0.1:47391` (plus a one-shot `/sync-credentials` only
  with `--sync-credentials`, the agent instance; contracts-runtime §17).
- Browser engine + "Open in WebView": `docs/DOCS-contracts-webview.md`.
- A page in English: `lib/platform/translate_page.dart`.
- Error reports (every error shown or escaped, every wait over 1 s → shared
  crdt_sync_flutter reporter → RTDB `/kartka/errors` → utils `app-errors`
  ingest → board ticket): `docs/DOCS-error-reports.md`.
- Feature dirs (`lib/sources`, `lib/library`, `lib/reader`, ...) belong to
  their parts; foundation never imports them.

## Rules that are enforced by tests

- No `dart:io` in `lib/` outside `lib/platform/io/`; `package:web` /
  `dart:js_interop` / `idb_shim` only in `lib/platform/web/`;
  `package:http` and `file_picker` only in `lib/platform/`
  (`test/platform/import_boundaries_test.dart`).
- Every `lib/` file is imported by `test/all_imports_test.dart` unless it is
  `// coverage:ignore-file` thin wiring (with a reason), so lcov cannot
  silently omit a file. 100 % line coverage (`scripts/check_coverage.py`).
- The wrapper port is defined once, `kartkaWrapperPort` in
  `lib/platform/wrapper_protocol.dart`; `desktop/test/protocol_test.dart`
  fails if the wrapper's copy differs. It must stay fixed: the browser keys
  IndexedDB by origin and the OAuth redirect is registered for it.
- The User-Agent is honest (`kartkaUserAgent`), never a browser string, and
  carries no personal data.

## Wrapper security model

Loopback bind only, plus: foreign `Host` → 421 (DNS rebinding), cross-site
`Origin` on writes → 403, API routes need `x-kartka: 1` (a cross-site page
cannot add it without a preflight, and OPTIONS is never granted), no
`Access-Control-Allow-Origin` anywhere. `/proxy` forwards only allow-listed
headers, never `Via` / `X-Forwarded-*`, always the Kartka UA. Secrets live in
`~/.config/kartka/secrets.json` at 0600, never in browser storage.
`/sync-credentials` follows the same rules and serves its seed once per
launch (410 after); a refused or bad read consumes nothing and logs no content.

## Agent instance (headless E2E, never kuhy's screen)

`tools/agent/kartka_agent.sh start|stop|status|<verb>` runs an isolated
wrapper on 47392 and a headless chromium (CDP 9342) as `systemd-run --user`
units, with data in `~/.local/share/kartka-agent/`. Other verbs pass through
to `flutter_web_drive` (kuhyx/utils; README there): `tree`, `tap "<label>"`,
`text --file`, `key`, `scroll`, `wait`, `shot`, `console`. It serves the
existing `build/web`, so rebuild that first when lib/ changed. `fault <host|*> <mode>` / `fault clear`
injects `/proxy` faults (offline, abort-once, page-500, webview,
upstream-dns, gone, slow-pages[:ms], slow-details[:ms], slow-images[:ms], hide-newest;
`desktop/lib/src/faults.dart`); `hits <since ISO UTC>` lists the reader
probe entries since then, each tagged `[clean]` or with the fault in force
(read it before blaming code for a hit); `tools/agent/uploadable.dart`
judges a diagnostics log by the app's upload rule. The agent wrapper runs with
`--agent`, so its app never uploads error reports (no board tickets). Flows in
`tools/agent/flows/` log numbered steps and exit non-zero with the failing
step and a screenshot: `f0_smoke.sh` (shell + tab switch + non-blank shot),
`f3_sync.sh [title chapter [trigger_epoch]]` (signs in to the real /kartka
RTDB, then the chapter reads as read within 10 s), `f4_reader_sweep.sh
[count [limit_ms]]` (opens the newest Updates chapters; fails on an open
over 1 s), `f6_chapter_advance.sh [limit_ms [runs]]` (a MangaDex manga
outside the library: swipes past a chapter's end, fails on a next-chapter
wait over 1 s), `f7_page_turns.sh [limit_ms [turns [read_ms]]]` (the same
manga at a reading pace: fails on a page spinner over 1 s),
`f8_newer_chapter.sh [limit_ms]` (a chapter newer than the stored list:
fails unless it opens within 1 s), `f9_library_launch.sh [limit_ms
[runs]]` (reloads the app; fails on a library spinner over 1 s). The agent runs
the wrapper as a cached exe (`desktop/.dart_tool/kartka_desktop`), never
`fvm dart run`, which holds a build slot for as long as it serves. Sign-in uses no password:
the account is Google-only. When `~/.config/kartka-agent/firebase_auth.json`
exists, `start` passes it as `--sync-credentials`, and the app adopts it
once (contracts-runtime §17). With no seed, f3 exits 1 and prints kuhy's
one-tap command (`SEED_CMD` in `tools/agent/lib.sh`, crdt-sync
`tool.seed_session --app kartka-agent --app kartka-source-eval`). Never point
the agent at 47391 or `~/.local/share/kartka-desktop/`.

## Conventions

- Dart 3.13 constructor syntax (`const new(...)`, `factory fromJson(...)`):
  very_good_analysis flags the old form.
- 250-line cap per file, code and prose (pre-commit + CI).
- Exact pins, newest stable (`scripts/check_dependency_freshness.sh`).
- Commits: `<area>: <imperative summary>` + attribution trailer. Never
  `--no-verify`.
- Phone: `adb install -r` only. Never uninstall or `pm clear` (wipes the
  library).
- UI tokens come from `design_system` (kuhyx/utils): no local colours.
