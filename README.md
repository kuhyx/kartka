# Kartka shows you manga on Android and on the desktop

This small app reads manga on Android and on the desktop.
On the desktop, a Chrome app window runs a Flutter web build.
A local wrapper serves that build.
The Polish word Kartka means a page.

- [`docs/DOCS-spec.md`](docs/DOCS-spec.md) sets the goal, the stack, and the bounds.
- [`docs/DOCS-contracts.md`](docs/DOCS-contracts.md) lists the ways that the parts talk.
- [`CLAUDE.md`](CLAUDE.md) tells you how to work on the app.

## These calls run the app

```bash
./run.sh            # for the desktop, it builds web, starts the wrapper, and shows the app window
                    # it skips the build when `build/web` is the build of this commit
./run.sh android    # it builds a `release` APK, runs `adb install -r`, and starts the app
```

The app needs `fvm`.
The `.fvmrc` file pins Flutter 3.50.3.
If `fvm` or Flutter is not there, `run.sh` installs both.
The app also needs a browser of the Chrome kind.
If you set `KARTKA_BROWSER`, the app skips the search and takes that browser.
When you have the OAuth client codes, you put them in `~/.config/kartka/oauth.json`.
The build gets that file through `--dart-define-from-file`.

The wrapper takes the `127.0.0.1:47391` port.
If a tool holds that port, the wrapper stops its start.
The app ties its browser data to that port.
The OAuth path back to the app needs that port too.

## These calls run the tests

```bash
fvm flutter test               # it tests the app
(cd desktop && fvm dart test)  # it tests the wrapper
scripts/coverage.sh            # it tests both and needs 100 % line coverage
```

## A script puts the app in your desktop list

`desktop/install_desktop_entry.sh` installs the icon and a `.desktop` entry.
The entry sets the WM class to `kartka`.
