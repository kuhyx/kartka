# The `library` step checks your own `manga`

This page adds a part to `DOCS-source-eval.md`.

```bash
uv run source-eval library import --backup F
uv run source-eval library run --run R [--publish] [--ids ...]
```

## The step checks your `library`

- The `ranking` scores each source on a `sample`, not on your `library`.
- So a cut could leave a `library` entry with no kept source.
- `library import` reads the entries of a `Kartka` backup.
- It keeps them in the `state` folder, out of the `repo`.
- `library run` asks `AniList` for the other names of each entry, once.
- Then it asks each kept source for each entry.
- The `report` of the run gives the kept ones.
- `--ids` can name other ones.
- It writes `out/library.json`: the share of entries a kept source has.
- That file lists each entry with no kept source, and its old source.
- A search error gives an entry the `unsure` mark.
- `--publish` adds that file to the run `meta` as `library`.
- The `weekly.sh` job runs it after `ramp finish`.
- With `KARTKA_LIBRARY_BACKUP` set, the job reads that backup first.
