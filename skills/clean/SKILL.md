---
name: clean
description: Clean and organize a media folder (downloads landing folder, movie or TV library, a library sorted by person or artist) by the rules in your clean config. It quarantines disguised executables, names files consistently, flattens release folders, matches subtitles, finds duplicates by frame fingerprint, queues HEVC re-encode candidates and remuxes .ts to .mp4. Use for "clean <target>", e.g. "clean movies", "clean downloads".
---

# clean <target>

The argument after `clean` names a **target** from your config. Each target has a `type` (below) that sets its rules, plus a path and any overrides. If the target isn't in the config, ask what folder it is and which type fits, do the work, then offer to add it to the config.

## Config

Read the config before anything else. Look in this order: `$CLEAN_CONFIG`, `./.clean/config.yaml`, `~/.config/clean/config.yaml`. If none exists, copy [`templates/config.yaml`](templates/config.yaml) there, fill in what you can detect (OS, drives, ffmpeg, GPU), and ask the user for the rest before touching any files. Everything personal lives in the config: paths, naming templates, alias maps, which folders to leave alone, encoder settings, and what may be deleted without asking.

Each target's admin data lives in `<target root>/_admin/` (hidden on Windows): `log.tsv` (`at, action, old, new, note`, one row per move/rename/delete), `media.tsv` (ffprobe cache: `path, size, duration, width, height, codec, transfer, fp`) and any queue or result files below.

## Ground rules

- **Move and rename freely; delete only where the config allows it.** Everything else goes to `<root>/_junk (delete me)/` (emptied folders to `_empty folders/` inside it) for the user to empty.
- **Where commands run.** Use a local shell when the files are local. If the folder is on another machine reached through a bridge or remote shell, keep each call short (under ~3 minutes) and never background long jobs. Heavy work (encoding, large cross-drive moves, writing whole videos back over a slow link) goes into a script the user runs on that machine; always paste the full command to run, labeled with its shell.
- **Large or cross-drive moves on Windows:** plan `source<TAB>destination` lines into `_admin/moves.tsv`, write a PowerShell script that `Move-Item`s (same volume) or `robocopy /MOV`s (cross volume) each line and writes a result file, have the user run it, then update `log.tsv` from the result.
- **PowerShell quoting:** paths go in single quotes; double any `'` and also the curly quotes `’` and `‘`, which PowerShell treats as single quotes.
- **Files in use:** skip locked files, or any the user says they're watching, and list them as skipped.
- **Log everything** to `log.tsv`; keep the ffprobe cache current (refresh changed or new files, drop rows for files that are gone).

## Every target, in this order

### 1. Quarantine disguised executables (always first)
Check every file in scope for a program posing as media: `.scr .exe .com .bat .cmd .pif .msi .js .vbs .lnk` (outside folders the config marks as shortcut folders), double extensions like `.mp4.exe`, and any file whose first bytes are `MZ` but whose name reads like a video. Site junk such as an `.exe` or `.url` next to a movie counts too.
- Quarantine it in the same pass, without asking: rename to `<name>.<ext>.quarantined` and move it to `<root>/_quarantine/`.
- Put the warning at the very top of the reply in plain words: what it is (`file` output), where it was, that it's quarantined, and "don't open it".
- Folders the config lists under `installers_ok` (game repacks, app installers) are expected to hold `setup.exe`; leave those alone.

### 2. .ts → .mp4 remux (lossless)
Raw `.ts` streams (browser HLS downloads, recordings) get repackaged into `.mp4` by stream copy, not re-encoded.
- Write `<root>/_admin/remux-ts.ps1` (or `.sh`) listing the `.ts` files and have the user run it on the machine that holds them.
- Per file: `ffmpeg -hide_banner -loglevel error -y -fflags +genpts -i "<in>.ts" -map 0:v -map 0:a? -c copy -bsf:a aac_adtstoasc -movflags +faststart "<in>.mp4"`; on a non-zero exit, retry without `-bsf:a aac_adtstoasc`.
- **Pass:** exit 0, mp4 duration within 2 s of the .ts (ffprobe both), mp4 size ≥ 80% of the .ts. On pass delete the `.ts`; on fail delete the partial `.mp4`. Results go to `_admin/remux-done.tsv` (`path, ok|fail, reason`).
- Afterwards route the new `.mp4` files by the target's rules and give them the re-encode check.

### 3. Re-encode candidates (queued, never encoded inline)
Find videos worth re-encoding to HEVC and add them to a queue; a separate runner on the machine with the GPU does the encoding.
- ffprobe each video ≥ `reencode.min_mb` (default 300 MB): codec, width, height, color_transfer, duration.
- **Candidate:** codec h264 / mpeg4 / msmpeg4 / vc1 / wmv / mpeg2, width ≤ 2600, not HDR or Dolby Vision (color_transfer not `smpte2084` or `arib-std-b67`), and total bitrate ≥ 1.6× the target. Targets: ≈ 3.5 Mbps video at 1080p, 2.0 at 720p, 1.2 at SD, plus ~0.6 for copied audio (override in config).
- **Skip:** HEVC/AV1, 4K/HDR/DV, low-bitrate encodes (around 2.6 Mbps or less), anything under a folder in `reencode.never` (your own recordings, for example).
- Estimated saving = size − duration × target bitrate. Sort by GB saved per runtime minute.
- Write `queue-<target>.tsv` (`path<TAB>est GB saved<TAB>est minutes`; `#` lines ignored) in `reencode.queue_dir`. A good runner encodes one job at a time with the configured encoder (e.g. `hevc_nvenc -preset p5 -tune hq -cq 24`, or `libx265 -crf 24` without a GPU), copies audio and subtitles, and passes a file only on exit 0, duration within 2 s, new ≤ 85% of old, and an SSIM spot-check ≥ 0.96. It swaps the new file in place and keeps the original under `_reencode originals/<same path>`, or deletes it if the config's `reencode.delete_originals` is true.
- **Moves and queues:** when a clean moves or renames a file that's in any queue, rewrite that queue line in the same pass. If the file already has an `ok` result, comment the line out instead (`# done; renamed to <new path>`). Don't rename files that a running batch is about to encode; tidy them after.
- Report the candidate count and estimated GB.

### 4. Duplicates by frame fingerprint
1. Every video needs a `media.tsv` row with a duration (ffprobe new or changed files in parallel, e.g. `xargs -P8`).
2. Candidates are pairs whose durations are within ~1.5 s.
3. Confirm by fingerprint, never by name: `ffmpeg -ss <50% of the shorter duration> -frames:v 1 -vf scale=16:16,format=gray -f rawvideo -` for each file, then the mean absolute difference of the 256 bytes. **≤ ~21 = same video** (re-encodes land at 0–20), **≥ 45 = different**; in between, compare more timestamps. Cache it in `fp`.
4. Keep one copy (the target's `dupes.keep`: `smallest` or `best` = highest resolution, then HEVC, then the better name). Delete the others only if the config allows deletes for this target; otherwise move them to `_junk (delete me)/dupes/` and list them.

## Target types

### `movies` (Plex/Jellyfin style, flat)
- **Flat:** pull every movie file out of its release folder to the top level; the emptied folder goes to junk.
- **Naming:** `Title (Year) [res] [codec] [edition].ext`, e.g. `Dream Scenario (2023) [1080p] [HEVC].mkv`. Title-case, drop release-group and site junk (`YTS`, `rarbg`, `[TGx]`, `WEBRip`, audio specs, group names). Keep `[2160p]`, `[HDR]` and `[DV]`. Look the year up rather than guess.
- **Subtitles:** move each `.srt/.ass/.sub+.idx` beside its movie as `<movie base name>.<lang>[.forced|.sdh].srt`. Take the language from the old name or a `Subs/` folder (`2_English.srt` → `en`). Several in one language: keep the largest as main and tag or number the rest. Unmatched subs go to `_junk (delete me)/orphan subs/`. Renaming a movie renames its subtitles.
- **Junk:** samples (`sample` in the name, or under ~150 MB beside a full movie), `.nfo .txt`, posters and screenshots, `.url/.lnk`. Extras and featurettes go to `Extras/<Title (Year)>/`.
- **Two copies of one movie:** list both (size, res, codec); keep one only when the user says.
- Files that aren't movies (games, apps): list them, don't move them.

### `tv`
Same as movies, except shows keep folders: `Show Name (Year)/Season 01/Show Name (Year) - S01E01 - Episode Title [res] [codec].ext`. Flatten release folders into that structure and put subtitles beside each episode.

### `downloads` (a landing folder; sorts into other targets)
Sort each item at the top level only, then run the destination target's rules on what moved. Existing subfolders the config lists in `keep` stay where they are.
- TV episodes or seasons (`S01E01`, `Season 1`, `1x01`) → the config's `tv` target. Movies → its `movies` target. Anything matching another target's `match` rules (site names, keywords, extensions) → that target.
- `installers_ok` items (games, repacks, `.iso`, `setup*.exe`): leave them and list them.
- Unclear items: leave them and ask.
- If a destination is on another drive, use the move script (see Ground rules) and tell the user to refresh their media server afterwards.

### `people` (a library sorted by person: artists, speakers, creators, family members)
- **One folder per person**, named by the config's canonical name. A person gets a folder only at `cutoff` or more items (default 3; count every item their name appears in). Under the cutoff → `Other/`. Re-check each run: folders that drop under go back to `Other`; people in `Other` who reach it get a folder.
- **Shared items** live in the folder of the first-named person who has (or qualifies for) a folder; keep everyone in the file name. List items found outside a named person's folder in `_admin/collabs.tsv`.
- **Aliases:** the config's `aliases` map (and an optional `aliases.tsv`: `alias, site, name, source, added`) folds alternate names into one canonical name, for routing, naming and the cutoff.
- **Naming:** the target's `naming` template, default `Source - Person(s) - Title (YYYY-MM-DD) [res] [tags].ext`. Dates become `YYYY-MM-DD`. Strip site junk listed in `strip`. Title-case release-name words; fix possessives (`dave.s` → `Dave's`).
- **Release folders and loose files at the top level:** pull the video out, rename it, route it. Nothing stays loose at the top level.
- **Group folders** listed in `keep_groups` stay as they are, except that items whose person has a folder move to that person. Other group folders (labels, series) get broken up into person folders or `Other`.
- **Nameless items in `Other`:** read embedded tags first (`ffprobe -show_entries format_tags`); release names often hide there. Only rename from an outside lookup when the match is unambiguous (e.g. runtime matches); otherwise list it as unfound.
- **Newest-first feed (optional):** with `feed: true`, keep `_new/` holding one shortcut per item named `YYYY-MM-DD HHMM - <file name>`, dated when the item first arrived (stored in `media.tsv`, never changed after). Moves update the target; deletes remove the shortcut. Never count shortcuts as items.

## Finish

Give a short summary: quarantined files first (if any), then what moved and where, new folders, junk collected, duplicates (and GB freed), remux results, re-encode candidates and estimated GB, items skipped, and anything that needs the user's call. Paste every command the user has to run, in full, labeled with its shell.
