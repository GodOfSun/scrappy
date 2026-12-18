# ROM path regression trace

The fixtures in `fixtures/rom_paths.lua` contain synthetic source names; no ROM is needed or renamed.

| Stage | Existing behavior / regression risk |
| --- | --- |
| `helpers/config.lua` / `scenes/main.lua` | Discovery maps relative platform folders to roots, but deduplicates leaf folder names across cards. Native directory enumerations return literal filenames; main subsequently deduplicates by extensionless title. |
| `scenes/main.lua` | Fetch include files are newline-separated relative filenames. Fetch and generation include names derive from sanitized platform/folder names, so distinct names can collide. Queued games and the map use display titles rather than source identities. |
| `lib/skyscraper.lua` | `generate_command` builds shell command strings; the positional ROM uses double-quote escaping, while input and include-file paths are interpolated without equivalent escaping. |
| `lib/backend/skyscraper_backend.lua` | The fetch worker re-parses the shell command to find the include file, trims ROM lines, and rewrites each entry into a single shared include file. Parsed output titles are sent as game identifiers. |
| `lib/backend/skyscraper_generate_backend.lua` / `lib/parser.lua` | The generation worker parses human-readable titles, strips extensions from the task game, and emits completion using the original game label; chunk labels repeat across groups. |
| `scenes/main.lua` | Completion is matched by platform and game label, then falls back to removing an unrelated task. |

The shell boundary and Skyscraper's own filename interpretation are separate: escaping can preserve the argument delivered by the shell without proving that Skyscraper preserves it internally. The RG35XX probe must compare positional and include-list invocations before selecting a supported mode.
