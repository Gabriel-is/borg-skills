# clean — sources and changelog

## Origin

Grown from a personal media-cleanup routine run through Claude Code against a Windows PC over a remote-device bridge: a downloads folder, a Plex movie and TV library, and libraries sorted by person. This public version keeps the rules that held up in daily use and moves every personal detail (paths, names, aliases, delete permissions, encoder) into a config file.

## Other sources and what each contributed

| Source | Taken | Not taken |
|---|---|---|
| [Plex naming guides](https://support.plex.tv/articles/naming-and-organizing-your-movie-media-files/) and [Jellyfin's](https://jellyfin.org/docs/general/server/media/movies/) | `Title (Year)` movies, `Show (Year)/Season 01/… - S01E01 -` TV, subtitles beside the video sharing its base name with `.lang[.forced|.sdh]` | Per-movie folders (flat works fine and is easier to scan) |
| [FileBot](https://www.filebot.net/) / [tinyMediaManager](https://www.tinymediamanager.org/) | Look up the year instead of guessing; extras in their own folder | Paid/GUI renaming as a dependency |
| [Tdarr](https://home.tdarr.io/) / [Unmanic](https://docs.unmanic.app/) | A queue plus a separate GPU runner; pass checks before replacing the original | Re-encoding everything; transcoding HDR or already-efficient files |
| ffmpeg docs (`-c copy`, `aac_adtstoasc`, `+faststart`, `ssim`) | Lossless .ts → .mp4 remux with a fallback; SSIM spot-check for encodes | — |
| Perceptual-hash dedupe tools ([czkawka](https://github.com/qarmin/czkawka), dupeGuru) | Compare frames, not names; duration prefilter | Full-video hashing (slow over a remote link); a 16×16 gray frame at the midpoint is enough with a second look for borderline scores |

## Design decisions

- **Quarantine first, no asking.** A disguised executable left in place with only a note got double-clicked once. Renaming to `.quarantined` and moving it is cheap and reversible.
- **Collect, don't delete, by default.** Junk and dupes go to `_junk (delete me)/` unless the config allows deletes for that target.
- **Heavy work runs where the files are.** Remote shells time out and slow links make writing whole videos back painful, so remuxes, encodes and cross-drive moves become scripts the user runs, with the full command pasted every time.
- **Queues stay valid across moves.** Any rename rewrites queue lines in the same pass; finished jobs are commented out rather than re-queued.

## Changelog

- **v0.1 (2026-12-07):** first public version. Target types `movies`, `tv`, `downloads`, `people`; quarantine, remux, re-encode queue and fingerprint dupes on every target; config template.
