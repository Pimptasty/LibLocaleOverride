-- `arg`, `os` and `io` are plain Lua 5.1; the WoW-only globals list does not have them.
---@diagnostic disable: undefined-global

-- What a translation still has to do, so a change to the English text means translating only the
-- difference, not a whole file again. Dev-only (tools/ is in .pkgmeta's ignore list).
--
--     lua tools/locale_sync.lua <enUS.lua> <locale.lua> [more locale files...]
--
-- e.g., from this repo's folder:
--
--     lua tools/locale_sync.lua ../TOGTools/Locale/enUS.lua ../TOGTools/Locale/deDE.lua
--
-- For each locale file it prints the rows enUS has and the locale lacks (ready to paste, English as
-- the value to translate), the keys enUS no longer has (to delete), and rows whose placeholders no
-- longer match. Any locale-file shape the TOG addons use is read: ns.Locales.<code>,
-- FGI.L.<code>, LibLocaleOverride:RegisterLocale, AceLocale:NewLocale. The language code is the
-- file's base name. Exits 1 when any file has something to do, 0 when all are in step.
-- The brief a translator works from is docs/TRANSLATING.md.

local here = (arg and arg[0] or ""):match("^(.*[/\\])") or ""
local checks = dofile(here .. "locale_checks.lua")

local function main(argv)
	if #argv < 2 then
		io.stderr:write("usage: lua tools/locale_sync.lua <enUS.lua> <locale.lua> [more...]\n")
		return 2
	end
	local dirty = false
	for i = 2, #argv do
		local report = checks.sync(argv[1], argv[i])
		io.write(checks.formatDiff(report, report.code), "\n")
		if #report.missing + #report.stale + #report.problems > 0 then dirty = true end
	end
	return dirty and 1 or 0
end

os.exit(main(arg or {}))
