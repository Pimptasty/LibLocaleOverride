-- `io`, `loadstring` and `setfenv` are plain Lua 5.1; the WoW-only globals list does not have them.
---@diagnostic disable: undefined-global

-- Locale tooling for any addon whose text goes through LibLocaleOverride. Nothing in here knows
-- about a particular addon: every function takes locale tables, file paths or source text and
-- returns what it found, so the caller decides which files and tables to feed it.
--
-- Dev-only. tools/ is in .pkgmeta's ignore list, so none of this reaches a player. Two users:
--   * tools/locale_sync.lua, the command that says what a translation still has to do;
--   * a consumer's specs, from a repo beside this one in the AddOns folder:
--         local checks = dofile("../LibLocaleOverride/tools/locale_checks.lua")
-- That path and the function names below are a contract (inbox thread a94a3de8, TOGTools,
-- 2026-11-29): change neither without telling the consumers. The detectors are ported from
-- TOGTools' Tests/locale_checks.lua and Tests/locale_spec.lua, which carry FastGuildInvite's
-- escape, layout and name rules, so every consumer holds its translations to one rule set.
-- Specced in Tests/locale_checks_spec.lua. How to translate: docs/TRANSLATING.md.

local M = {}

----------------------------------------------------------------------------------------------------
-- Values: what a translation shows on screen
----------------------------------------------------------------------------------------------------

-- A backslash followed by a Lua 5.1 escape letter, a digit, a quote or another backslash: an
-- escape Lua did not process. A long-bracket literal ([=[...]=]) processes none, so
-- [=[\226\128\148]=] shows the twelve characters on screen instead of an em dash. Case-sensitive on
-- purpose: a texture path such as Interface\Icons is content. |T...|t spans and a value that is a
-- single Interface\ path are skipped.
function M.hasRawEscape(s)
	if type(s) ~= "string" then return false end
	s = s:gsub("|T.-|t", "")
	if s:match("^Interface\\[^%s]+$") then return false end
	return s:find("\\[abfnrtv%d\"'\\]") ~= nil
end

-- A C0 control byte other than tab, newline and carriage return: the trace of a decimal escape whose
-- later digits were turned into native numerals ("\226" written as "\2" plus two Bengali digits).
function M.hasControlByte(s)
	return type(s) == "string" and s:find("[\1-\8\11\12\14-\31]") ~= nil
end

-- In SOURCE text: a one- or two-digit decimal escape followed straight by a non-ASCII byte, which is
-- the same corruption when it happens to decode to tab, newline or carriage return. Three digits are
-- fine (Lua stops there). Escaped backslashes are removed first so "\\1" is not an escape.
-- Returns the offending snippets.
function M.shortEscapesBeforeNonAscii(src)
	local hits = {}
	src = src:gsub("\\\\", "")
	for at, digits in src:gmatch("()\\(%d+)") do
		local nextByte = src:byte(at + 1 + #digits)
		if #digits < 3 and nextByte and nextByte >= 128 then
			hits[#hits + 1] = src:sub(at, at + #digits + 3)
		end
	end
	return hits
end

-- A key that opens or closes with a newline: the caller's spacing has leaked into the lookup, so
-- changing that spacing in English orphans every translation of the row.
function M.isLayoutKey(key)
	return type(key) == "string" and (key:match("^\n") ~= nil or key:match("\n$") ~= nil)
end

-- Every key and value in `tbl` that `bad` flags, as sorted "KEY ..." / "VALUE ..." lines.
function M.collect(tbl, bad)
	local hits = {}
	for k, v in pairs(tbl) do
		if bad(k) then hits[#hits + 1] = "KEY   " .. ("%q"):format(tostring(k)) end
		if bad(v) then hits[#hits + 1] = "VALUE " .. ("%q"):format(tostring(k)) .. " = " .. ("%q"):format(tostring(v)) end
	end
	table.sort(hits)
	return hits
end

-- The keys whose English names `brand` but whose translation does not: a product name is not
-- translated, and a row that drops it tells the player nothing about whose window it is.
function M.brandDropped(enUS, tbl, brand)
	local out = {}
	for key, value in pairs(tbl) do
		local base = rawget(enUS, key)
		if type(base) == "string" and type(value) == "string" and base:find(brand, 1, true)
		   and not value:find(brand, 1, true) then
			out[#out + 1] = key
		end
	end
	table.sort(out)
	return out
end

----------------------------------------------------------------------------------------------------
-- Placeholders: what string.format will be handed
----------------------------------------------------------------------------------------------------

-- The format directives in a string, in order, as "s,d", ignoring a literal "%%". The space flag
-- is left out on purpose: prose that is never formatted ("drops below the % set") would otherwise
-- read as a "% s" directive a translation had to keep.
function M.placeholders(s)
	local out, i = {}, 1
	while true do
		local p = s:find("%", i, true)
		if not p then break end
		if s:sub(p + 1, p + 1) == "%" then
			i = p + 2
		else
			local spec = s:match("^%%[%-+#0]*%d*%.?%d*[cdiouxXeEfgGqs]", p)
			if spec then
				out[#out + 1] = spec:sub(-1)
				i = p + #spec
			else
				i = p + 1
			end
		end
	end
	return table.concat(out, ",")
end

-- The rules every locale keeps against enUS: only keys enUS has, every value a string, and the
-- same placeholders in the same order. A translation with one %s too few makes string.format raise
-- "bad argument" at the call site, the first time a player opens that panel. Returns a sorted list
-- of problems (empty = clean).
function M.checkLocale(code, tbl, enUS)
	local problems = {}
	for key, value in pairs(tbl) do
		local base = rawget(enUS, key)
		if base == nil then
			problems[#problems + 1] = code .. ": key not in enUS: " .. tostring(key)
		elseif type(value) ~= "string" then
			problems[#problems + 1] = code .. ": not a string: " .. tostring(key)
		elseif type(base) == "string" and M.placeholders(value) ~= M.placeholders(base) then
			problems[#problems + 1] = ("%s: placeholders %q differ from enUS %q for key %s")
				:format(code, M.placeholders(value), M.placeholders(base), tostring(key))
		end
	end
	table.sort(problems)
	return problems
end

-- A placeholder glued onto a word: the shape of an English plural built by passing "" / "s"
-- ("%d mail%s"), which cannot be translated because most languages do not pluralise by adding
-- letters. Colour codes (|cffaaaaaa%s, |c%s) and |r / |t / |T / |n / |h / |H are escapes, not
-- words, and a literal %% is not a placeholder.
function M.gluedPlaceholder(s)
	if type(s) ~= "string" then return false end
	s = s:gsub("|c%x%x%x%x%x%x%x%x", "|"):gsub("|c%%s", "|"):gsub("|[rtTnhH]", "|"):gsub("%%%%", "")
	s = s:gsub("%%[%-+#0]*%d*%.?%d*[cdiouxXeEfgGqs]", "\0")
	return s:find("%a%z") ~= nil
end

----------------------------------------------------------------------------------------------------
-- Source scans
----------------------------------------------------------------------------------------------------

-- Walks `src` the way the Lua lexer splits it, as far as these scans care: line comments, long
-- comments, long strings, quoted strings, and one character at a time otherwise. For each token
-- onToken(i, e, kind) is called, kind one of "comment", "long", "string", "char"; i..e is the
-- token's extent and the return value, when given, is where the token really ended (so a caller
-- that reads a whole word from a "char" can skip past it).
local function eachToken(src, onToken)
	local i, n = 1, #src
	while i <= n do
		local c = src:sub(i, i)
		local e, kind
		if c == "-" and src:sub(i + 1, i + 1) == "-" then
			local eq = src:match("^%[(=*)%[", i + 2)
			if eq then
				local _, close = src:find("]" .. eq .. "]", i + 2, true)
				e = close or n
			else
				local nl = src:find("\n", i, true)
				e = nl and nl - 1 or n
			end
			kind = "comment"
		elseif c == "[" and src:match("^%[=*%[", i) then
			local eq = src:match("^%[(=*)%[", i)
			local _, close = src:find("]" .. eq .. "]", i, true)
			e, kind = close or n, "long"
		elseif c == '"' or c == "'" then
			local j = i + 1
			while j <= n do
				local d = src:sub(j, j)
				if d == "\\" then j = j + 2
				elseif d == c then break
				else j = j + 1 end
			end
			e, kind = math.min(j, n), "string"
		else
			e, kind = i, "char"
		end
		i = (onToken(i, e, kind) or e) + 1
	end
end

-- The locale keys `src` reads, added to `out` as key -> `path` (the first path to read a key wins);
-- returns `out`. A key is a quoted literal indexed straight off a locale table name -- by default
-- `L` or `CL`, bare or as the last segment of a dotted name (addon.L["..."], ns.CL["..."]). A
-- literal is decoded by Lua itself, so escapes in a key ("\n") compare exactly. A key read through a
-- variable (L[x]) cannot be seen from source; the caller names those through `markers` / `fields`.
--
-- opts (all optional):
--   names   = { L = true, CL = true }  the table names whose index is a key read
--   markers = { "N_" }                 marker calls: N_("...") is a key (gettext's no-op marker, for
--                                      an English name kept in a data table and shown through L[x])
--   fields  = { "label" }              field assignments: .label = "..." is a key (a value looked up
--                                      as L[obj.label] where it is shown)
function M.scanKeys(src, path, out, opts)
	opts = opts or {}
	local names = opts.names or { L = true, CL = true }
	out = out or {}
	eachToken(src, function(i, j, kind)
		if kind ~= "string" then return end
		local before = " " .. src:sub(math.max(1, i - 48), i - 1)
		local after  = src:sub(j + 1, j + 8)
		local name   = before:match("([%w_%.]+)%s*%[%s*$")
		name = name and name:match("([%w_]+)$")
		local isKey = name ~= nil and names[name] == true and after:match("^%s*%]") ~= nil
		for _, marker in ipairs(opts.markers or {}) do
			if before:match("[^%w_%.]" .. marker .. "%s*%(%s*$") and after:match("^%s*%)") then isKey = true end
		end
		for _, field in ipairs(opts.fields or {}) do
			if before:match("%." .. field .. "%s*=%s*$") then isKey = true end
		end
		if isKey then
			local value = assert(loadstring("return " .. src:sub(i, j)))()
			out[value] = out[value] or path
		end
	end)
	return out
end

-- The line numbers where `src` reads a locale table outside every function body. Such a read runs
-- once, when the file loads -- before the addon applies the player's stored language -- so it keeps
-- the start-up language whatever the player picks, until /reload. By default only `L` counts: a
-- client-language table (CL, from GetClientLocale) is fixed for the session, so reading it at file
-- scope is safe. A dotted read (addon.L[...]) counts. Block depth is tracked by keyword:
-- `function`, `if`, `do` (which covers `for` and `while`) and `repeat` open a block; `end` and
-- `until` close one.
--
-- opts.names = { L = true } overrides which table names count.
function M.fileScopeReads(src, opts)
	local names = (opts and opts.names) or { L = true }
	local hits, stack, fnDepth, line = {}, {}, 0, 1
	eachToken(src, function(i, e, kind)
		if kind ~= "char" then
			local _, nl = src:sub(i, e):gsub("\n", "")
			line = line + nl
			return
		end
		local c = src:sub(i, i)
		if c == "\n" then
			line = line + 1
		elseif c:match("%d") then
			return i + #src:match("^[%w_%.]+", i) - 1
		elseif c:match("[%a_]") then
			local word = src:match("^[%w_]+", i)
			local prev = src:sub(i - 1, i - 1)
			local field = prev == "." or prev == ":"
			if not field and word == "function" then
				stack[#stack + 1] = true
				fnDepth = fnDepth + 1
			elseif not field and (word == "if" or word == "do" or word == "repeat") then
				stack[#stack + 1] = false
			elseif not field and (word == "end" or word == "until") then
				if table.remove(stack) then fnDepth = fnDepth - 1 end
			elseif names[word] and fnDepth == 0 and src:match("^%s*%[", i + #word) then
				hits[#hits + 1] = line
			end
			return i + #word - 1
		end
	end)
	return hits
end

-- The keys a locale file assigns, in the order its source assigns them (`["..."] =`, first
-- occurrence only). Used to list missing keys in the English file's order, so a translator meets
-- them grouped the way the English file groups them.
function M.keyOrder(src)
	local order, seen = {}, {}
	eachToken(src, function(i, j, kind)
		if kind ~= "string" then return end
		if not src:sub(math.max(1, i - 8), i - 1):match("%[%s*$") then return end
		if not src:sub(j + 1, j + 16):match("^%s*%]%s*=[^=]") then return end
		local key = assert(loadstring("return " .. src:sub(i, j)))()
		if not seen[key] then
			seen[key] = true
			order[#order + 1] = key
		end
	end)
	return order
end

----------------------------------------------------------------------------------------------------
-- Loading
----------------------------------------------------------------------------------------------------

local function readFile(path)
	local fh = assert(io.open(path, "rb"), "cannot read " .. path)
	local src = fh:read("*a")
	fh:close()
	return src
end

-- Loads one locale file the way the client does (`local addonName, ns = ...`), in a private
-- namespace, and returns the table it registered plus its source text. By default that is
-- ns.Locales[code], the shape TOGTools uses; `extract(ns, code)` picks it out for any other shape.
-- The file runs with the real globals, so prefer loadAny for a file that writes one.
function M.loadLocaleFile(path, addonName, code, extract)
	local src = readFile(path)
	local chunk = assert(loadstring(src, "@" .. path))
	local ns = {}
	chunk(addonName, ns)
	local tbl
	if extract then
		tbl = extract(ns, code)
	else
		tbl = ns.Locales and ns.Locales[code]
	end
	return assert(tbl, path .. " did not register " .. code), src
end

-- A stand-in for LibStub that records what a locale file registers through LibLocaleOverride
-- (RegisterLocale(addon, code, tbl)) or AceLocale (NewLocale(addon, code) returning the table to
-- fill), whichever library it asks for.
local function recordingLibStub(found)
	local lib = {}
	function lib:RegisterLocale(_, code, tbl)
		found[code] = tbl
		return tbl
	end
	function lib:NewLocale(_, code)
		found[code] = found[code] or {}
		return found[code]
	end
	return setmetatable({}, { __call = function() return lib end })
end

-- Breadth-first, a table stored under the key `code` anywhere within a few levels of `root`.
local function findByCode(root, code)
	local queue, seen = { { root, 0 } }, { [root] = true }
	local head = 1
	while queue[head] do
		local t, depth = queue[head][1], queue[head][2]
		head = head + 1
		if type(rawget(t, code)) == "table" then return rawget(t, code) end
		if depth < 4 then
			for _, v in pairs(t) do
				if type(v) == "table" and not seen[v] then
					seen[v] = true
					queue[#queue + 1] = { v, depth + 1 }
				end
			end
		end
	end
end

-- Loads a locale file of ANY of the shapes the consumers use and returns its table plus its source.
-- The file runs in a sandbox: its globals land in a private table (falling back to the real ones for
-- reads such as `pairs`), GetLocale() answers `code`, and LibStub is a recorder. The table is then
-- whatever the file registered through LibStub, or the first table found stored under `code` in the
-- addon namespace or the file's new globals -- ns.Locales.deDE (TOGTools), FGI.L.deDE
-- (FastGuildInvite). opts.addonName is passed as the file's first vararg (default "Addon").
function M.loadAny(path, code, opts)
	opts = opts or {}
	local src = readFile(path)
	local chunk = assert(loadstring(src, "@" .. path))
	local registered, ns = {}, {}
	local env = setmetatable({
		LibStub = recordingLibStub(registered),
		GetLocale = function() return code end,
	}, { __index = _G })
	setfenv(chunk, env)
	chunk(opts.addonName or "Addon", ns)
	env.LibStub, env.GetLocale = nil, nil
	local tbl = registered[code] or findByCode(ns, code) or findByCode(env, code)
	return assert(tbl, path .. " registered no table for " .. code), src
end

----------------------------------------------------------------------------------------------------
-- Sync: what a translation still has to do
----------------------------------------------------------------------------------------------------

-- A Lua double-quoted literal for `s` that survives being pasted into a locale file and edited by a
-- translator: \\, \", \n, \r and \t as named escapes, every other control byte as a THREE-digit
-- decimal escape (a shorter one runs into a following digit -- the shortEscapesBeforeNonAscii
-- defect), and UTF-8 left as raw bytes so the translator reads text, not numbers.
function M.quote(s)
	return '"' .. s:gsub('[%c"\\]', function(c)
		if c == "\\" then return "\\\\" end
		if c == '"' then return '\\"' end
		if c == "\n" then return "\\n" end
		if c == "\r" then return "\\r" end
		if c == "\t" then return "\\t" end
		return ("\\%03d"):format(c:byte())
	end) .. '"'
end

-- Compares one locale against enUS. Returns a report:
--   missing  = enUS keys the locale lacks, in `order` (enUS's source order) then any left sorted;
--   stale    = locale keys enUS no longer has, sorted -- delete them;
--   problems = checkLocale's findings on the keys both have (placeholders, non-strings).
-- A key whose English TEXT changed while the key stayed the same (an id-style key) cannot be seen
-- here: both tables still have it. Keyed-by-English-text locales turn every text change into one
-- missing key and one stale key, which this does see.
function M.diff(enUS, tbl, order, code)
	local missing, stale, listed = {}, {}, {}
	for _, key in ipairs(order or {}) do
		if rawget(enUS, key) ~= nil and rawget(tbl, key) == nil and not listed[key] then
			listed[key] = true
			missing[#missing + 1] = key
		end
	end
	local rest = {}
	for key in pairs(enUS) do
		if rawget(tbl, key) == nil and not listed[key] then rest[#rest + 1] = key end
	end
	table.sort(rest, function(a, b) return tostring(a) < tostring(b) end)
	for _, key in ipairs(rest) do missing[#missing + 1] = key end
	local kept = {}
	for key, value in pairs(tbl) do
		if rawget(enUS, key) == nil then
			stale[#stale + 1] = key
		else
			kept[key] = value
		end
	end
	table.sort(stale, function(a, b) return tostring(a) < tostring(b) end)
	return { missing = missing, stale = stale, problems = M.checkLocale(code or "locale", kept, enUS) }
end

-- The report as text for a translator: the missing rows ready to paste into the locale file with the
-- English as the value to replace, then the stale keys, then the problems. `tableName` is what the
-- locale file assigns through (default "L").
function M.formatDiff(report, code, tableName)
	tableName = tableName or "L"
	local out = {}
	local function add(s) out[#out + 1] = s end
	local function keyText(key)
		return type(key) == "string" and M.quote(key) or tostring(key)
	end
	add(("-- %s: %d missing, %d stale, %d problem(s)"):format(
		code, #report.missing, #report.stale, #report.problems))
	if #report.missing > 0 then
		add("")
		add("-- MISSING: translate the English value of each row, then add it to the locale file.")
		for _, key in ipairs(report.missing) do
			add(("%s[%s] = %s"):format(tableName, keyText(key), keyText(report.english[key])))
		end
	end
	if #report.stale > 0 then
		add("")
		add("-- STALE: enUS no longer has these keys. Delete their rows from the locale file.")
		for _, key in ipairs(report.stale) do add(("%s[%s]"):format(tableName, keyText(key))) end
	end
	if #report.problems > 0 then
		add("")
		add("-- PROBLEMS: fix these rows.")
		for _, p in ipairs(report.problems) do add("-- " .. p) end
	end
	return table.concat(out, "\n") .. "\n"
end

-- The whole sync for two files: loads both (loadAny), diffs, and returns the report (with
-- report.english = the enUS table, which formatDiff prints the values from). Codes default to the
-- files' base names (Locale/deDE.lua -> deDE).
function M.sync(enPath, locPath, opts)
	opts = opts or {}
	local enCode = opts.enCode or enPath:match("([^/\\]+)%.lua$")
	local code = opts.code or locPath:match("([^/\\]+)%.lua$")
	local enUS, enSrc = M.loadAny(enPath, enCode, opts)
	local tbl = M.loadAny(locPath, code, opts)
	local report = M.diff(enUS, tbl, M.keyOrder(enSrc), code)
	report.english, report.code = enUS, code
	return report
end

return M
