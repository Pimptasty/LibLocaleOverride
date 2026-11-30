# Translating an addon that uses LibLocaleOverride

The brief for whoever writes a locale file for one of these addons, person or agent. It is about
the **file**: what a translation must keep so that it loads, formats and shows correctly. Wording
and tone are the translator's job.

Every rule below has broken a shipped translation, or would break one without anyone noticing.
Most failures are silent: the game shows the wrong text, or the English, and nothing reports it.

## Before you start: translate only the difference

Do not retranslate a whole file because the English changed. Ask what is left to do:

```sh
lua ../LibLocaleOverride/tools/locale_sync.lua Locale/enUS.lua Locale/deDE.lua
```

Run it from the addon's folder. It can take several locale files after `enUS.lua`. It prints
three lists:

- **MISSING**: rows enUS has and the locale lacks, in enUS's order. Each one is a ready-to-paste
  Lua line with the English as its value. Translate the value and add the line to the locale file.
- **STALE**: keys enUS no longer has. Delete those rows.
- **PROBLEMS**: rows whose placeholders no longer match enUS, or whose value is not a string.

It exits 1 while there is anything to do and 0 once the file is in step. It reads every
locale-file layout these addons use (`ns.Locales.<code>`, a global `X.L.<code>`,
`RegisterLocale`, AceLocale's `NewLocale`) and takes the language code from the file name.

**One thing it cannot see:** in an addon whose keys are ids (`L["tab_scan"] = "Scan"`), if the
English **value** changes and the key stays the same, both files still have the key, so nothing
is reported. Keys that are the English text itself (`L["Open"] = "Open"`) do not have this blind
spot: a changed text is a new key, so it shows up as one MISSING row plus one STALE row.

## The rules

### Keys

1. **Copy every key byte for byte from enUS.lua.** The key is the lookup. Change one letter, one
   space or the case, and the row is never found, so the player sees English. Never translate a
   key, and never "fix" one.
2. **Only keys enUS has.** A key enUS lacks is dead weight that nothing reads.
3. **One file per language code, and it registers only its own code.** `deDE.lua` fills the German
   table and nothing else.

### Values

1. **Keep every `%s`, `%d` (and `%.1f`, `%5d`, ...) the English has, in the same order.**
   `string.format` hands the arguments out in order. One `%s` too few or too many, or a `%d` where
   the English has `%s`, raises an error at that call site the first time a player opens the
   panel. `%%` is a literal percent sign, not a placeholder: keep it as `%%`.
2. **Rephrase rather than reorder placeholders.** The WoW client does accept positional
   placeholders (`%2$s ... %1$s`; Blizzard's own `FriendsFrame.lua` formats one). Plain Lua 5.1,
   which runs the offline test suites, does not: it raises `invalid option '%$'`, and the
   placeholder check reads the row as wrong. Build the sentence around the English order instead.
3. **Do not build plurals by gluing on letters.** If the English is `"%d mail%s"` with `""` or
   `"s"` passed in, that row cannot be translated well. Report it to the addon, don't imitate it.
4. **Keep WoW's escape codes whole and balanced.** Each one must come through exactly as written:
   - `|cffRRGGBB ... |r` is a colour. Keep the `|c` code and its `|r`, and translate only the text
     between them.
   - `|T...|t` is an inline icon. Copy it exactly.
   - `|H...|h[...]|h` is a link. Copy it exactly, and translate only what is inside the `[...]`
     when the English does.
   - `|n` is a line break.
5. **Do not move the English spacing.** If the key starts or ends with a newline, the code that
   uses it adds that spacing. Keep the value's leading and trailing newlines the same as the
   English.

### Lua syntax

1. **Write every value as a double-quoted string: `"..."`.** Never use long brackets
   (`[[...]]` or `[=[...]=]`). Lua processes no escapes inside long brackets, so `\n` shows up as
   a backslash and an `n`, and `\226\128\148` shows up as twelve characters instead of a dash.
2. **Write non-English text as raw UTF-8**, typed as it appears: `"Öffnen"`, `"設定"`. Lua 5.1 has
   no `\u{...}` escape.
3. **If you must write a decimal escape, always use three digits** (`\010`, not `\10`). A shorter
   escape run straight into a digit becomes a different character, and a Bengali or Devanagari
   digit after `\2` turns into a control byte.
4. **Escape `"` as `\"` and `\` as `\\`** inside a value. Copy a texture path exactly as the
   English source line writes it.

### What stays in English

1. **Proper names stay as they are.** That covers the addon's own name, other addons' names and
   player-facing product names. A row whose English names the addon must still name it.
2. **Slash commands stay as they are**, and so does any word the player types after one. The game
   matches them literally.
3. **Use the game's own wording for game terms** where the client ships in that language: what
   the game calls a Guild, a Raid, a Realm, a class or a zone in that locale. A player recognises
   the client's word, and the addon should not invent its own. Languages the client does not ship
   have no official wording, so use the common term.

### Writing a large file

1. **Write it in chunks**, one section of the English file at a time, keeping its order and section
   comments. One huge write is where rows get dropped or duplicated.
2. **Assign each key once.** A second `L["x"] = ...` silently replaces the first.
3. **Run the sync tool again when you finish.** It should print `0 missing, 0 stale, 0 problem(s)`
   for a complete file.

## For the addon's test suite

The checks behind these rules are one module, `tools/locale_checks.lua`, which the sync tool uses
too. From a repo beside LibLocaleOverride in the AddOns folder:

```lua
local checks = dofile("../LibLocaleOverride/tools/locale_checks.lua")
```

| Function | Flags |
| --- | --- |
| `checkLocale(code, tbl, enUS)` | keys enUS lacks, non-strings, placeholder changes |
| `placeholders(s)` | the directives in a string, in order (`"s,d"`) |
| `gluedPlaceholder(s)` | an English plural built by appending letters |
| `hasRawEscape(s)` | an escape Lua did not process (long brackets) |
| `hasControlByte(s)` | a stray control byte (a cut-short decimal escape) |
| `shortEscapesBeforeNonAscii(src)` | the same, in source text |
| `isLayoutKey(key)` | a key that opens or closes with a newline |
| `brandDropped(enUS, tbl, brand)` | rows that lost the addon's name |
| `collect(tbl, detector)` | runs a detector over keys and values, as report lines |
| `scanKeys(src, path, out, opts)` | the keys a source file reads (`L[...]`, `CL[...]`, dotted) |
| `fileScopeReads(src, opts)` | `L[...]` read outside any function: stuck in the start-up language |
| `keyOrder(src)` | the keys a locale file assigns, in order |
| `loadLocaleFile(path, addon, code, extract)` / `loadAny(path, code, opts)` | load a locale file |
| `diff`, `formatDiff`, `sync`, `quote` | what the sync tool prints |

The path and these names are stable. LibLocaleOverride's own suite pins each of them in
`Tests/locale_checks_spec.lua`.
