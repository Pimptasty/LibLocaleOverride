-- `loadstring` is plain Lua 5.1; the WoW-only globals list does not have it.
---@diagnostic disable: undefined-global

-- tools/locale_checks.lua: the locale checks and the translation sync every consumer shares
-- (inbox thread a94a3de8). Its path and function names are a contract, so every exported function
-- is exercised here by name, each detector with a case it must flag and one it must pass.
local checks = dofile("tools/locale_checks.lua")
local FIX = "Tests/fixtures/locale/"

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

describe("locale_checks: values", function()
	it("hasRawEscape flags an unprocessed escape and passes real text, textures and paths", function()
		assert.is_true(checks.hasRawEscape([=[a \226\128\148 b]=]))
		assert.is_true(checks.hasRawEscape([=[\n\n%s]=]))
		assert.is_true(checks.hasRawEscape([=[say \"hi\"]=]))
		assert.is_false(checks.hasRawEscape("a \226\128\148 b"))
		assert.is_false(checks.hasRawEscape("|TInterface\\Icons\\Foo:16|t text"))
		assert.is_false(checks.hasRawEscape("Interface\\Icons\\INV_Misc_Bag_08"))
		assert.is_false(checks.hasRawEscape(42))
	end)

	it("hasControlByte flags a stray C0 byte and passes tab, newline and carriage return", function()
		assert.is_true(checks.hasControlByte("a\2\224\167\168"))
		assert.is_false(checks.hasControlByte("a\n\tb\r"))
		assert.is_false(checks.hasControlByte(nil))
	end)

	it("shortEscapesBeforeNonAscii finds a cut-short decimal escape and nothing else", function()
		local hits = checks.shortEscapesBeforeNonAscii("x = \"\\13\224\167\172\"")
		assert.equal(1, #hits)
		assert.equal("\\13", hits[1]:sub(1, 3))
		assert.equal(0, #checks.shortEscapesBeforeNonAscii("x = \"\\226\\128\\148\224\166\149\""))
		assert.equal(0, #checks.shortEscapesBeforeNonAscii("x = \"a\\\\1\224\166\149\""))
		assert.equal(0, #checks.shortEscapesBeforeNonAscii("x = \"\\1a\""))
	end)

	it("isLayoutKey flags a key that opens or closes with a newline, not one that holds one", function()
		assert.is_true(checks.isLayoutKey("\n\nOnly the officer."))
		assert.is_true(checks.isLayoutKey("Trailing\n"))
		assert.is_false(checks.isLayoutKey("First.\n\nSecond."))
		assert.is_false(checks.isLayoutKey(7))
	end)

	it("collect reports flagged keys and values, sorted", function()
		local hits = checks.collect({ ["\nk"] = "fine", ok = "\nv" }, checks.isLayoutKey)
		assert.same({ 'KEY   "\\\nk"', 'VALUE "ok" = "\\\nv"' }, hits)
		assert.same({}, checks.collect({ a = "b" }, checks.isLayoutKey))
	end)

	it("brandDropped lists the rows that lost the product name, and only those", function()
		local enUS = { ["Open Ultimate Tools"] = "Open Ultimate Tools", ["Close"] = "Close" }
		assert.same({ "Open Ultimate Tools" }, checks.brandDropped(enUS,
			{ ["Open Ultimate Tools"] = "Ouvrir les outils", ["Close"] = "Fermer", ["x"] = "y" }, "Ultimate Tools"))
		assert.same({}, checks.brandDropped(enUS,
			{ ["Open Ultimate Tools"] = "Ouvrir Ultimate Tools" }, "Ultimate Tools"))
	end)
end)

describe("locale_checks: placeholders", function()
	it("placeholders reads directives in order, ignoring %% and a bare %", function()
		assert.equal("s,d", checks.placeholders("%s has %d (100%%)"))
		assert.equal("d,s", checks.placeholders("%5d then %-10s"))
		assert.equal("", checks.placeholders("no directives, 50%% off, drops below the % set"))
	end)

	it("checkLocale catches a key enUS lacks, a non-string and a placeholder change", function()
		local enUS = { ["Open %s"] = "Open %s", ["Plain"] = "Plain" }
		assert.same({}, checks.checkLocale("deDE", { ["Open %s"] = "Öffnen %s", ["Plain"] = "Schlicht" }, enUS))
		local problems = checks.checkLocale("deDE", {
			["Not English"] = "x",
			["Plain"] = 5,
			["Open %s"] = "Öffnen %s %d",
		}, enUS)
		assert.equal(3, #problems)
		assert.is_truthy(problems[1]:find("key not in enUS: Not English", 1, true))
		assert.is_truthy(problems[2]:find("not a string: Plain", 1, true))
		assert.is_truthy(problems[3]:find('placeholders "s,d" differ from enUS "s"', 1, true))
	end)

	it("gluedPlaceholder flags an English plural and passes colour codes, escapes and %%", function()
		assert.is_true(checks.gluedPlaceholder("%d mail%s expiring"))
		assert.is_false(checks.gluedPlaceholder("|cffaaaaaa%s|r and %s%s, 100%%s, |c%s%d addons|r"))
		assert.is_false(checks.gluedPlaceholder(nil))
	end)
end)

describe("locale_checks: source scans", function()
	it("scanKeys counts L / CL reads, bare and dotted, and skips comments and long strings", function()
		local out = checks.scanKeys(table.concat({
			'local a = addon.L["Dotted L"] .. ns.CL[ "Dotted CL" ] .. addon.Lx["Not a key"]',
			'-- L["In a comment"]',
			'--[[ L["In a long comment"] ]]',
			'local s = [==[ L["In a long string"] ]==]',
			"print(L['Single \\'quoted\\''])",
			'print(L["Line\\nBreak"])',
		}, "\n"), "snippet")
		assert.equal("snippet", out["Dotted L"])
		assert.equal("snippet", out["Dotted CL"])
		assert.equal("snippet", out["Single 'quoted'"])
		assert.equal("snippet", out["Line\nBreak"])
		assert.equal(4, count(out))
	end)

	it("scanKeys keeps the first path, and honours names, markers and fields", function()
		local out = { ["Seen"] = "first.lua" }
		checks.scanKeys(table.concat({
			'T[ "Seen" ]',
			'local row = { name = N_("Marked") }',
			'tab.label = "Labelled"',
			'X_N_("Not marked")',
			'L["Not with these names"]',
		}, "\n"), "second.lua", out, { names = { T = true }, markers = { "N_" }, fields = { "label" } })
		assert.same({ Seen = "first.lua", Marked = "second.lua", Labelled = "second.lua" }, out)
	end)

	it("fileScopeReads finds a read at file scope and not one inside a function", function()
		local src = table.concat({
			'local L = addon.L',                                   -- 1: a capture, not a read
			'local TITLE = L["Title"]',                            -- 2: file scope
			'local T = { name = addon.L["Name"] }',                -- 3: file scope, dotted
			'function M.Draw()',                                   -- 4
			'    for i = 1, 2 do if i then print(L["In"]) end end', -- 5: inside a function
			'    local s = "end" -- end',                          -- 6: end in a string and a comment
			'end',                                                 -- 7
			'local f = function() return L["Late"] end',           -- 8: inside a function
			'repeat local x = 1.5e3 until true',                   -- 9
			'local AFTER = L[ "After" ]',                          -- 10: file scope again
			'BINDING_NAME_X = CL["Client"]',                       -- 11: the client table is allowed
			'--[[ two',                                            -- 12
			'lines ]] local LAST = L["Last"]',                     -- 13: after a long comment
			'local q = [[x',                                       -- 14
			']] t.end_ = obj:end()',                               -- 15: field names, not keywords
		}, "\n")
		assert.same({ 2, 3, 10, 13 }, checks.fileScopeReads(src))
		assert.same({ 11 }, checks.fileScopeReads(src, { names = { CL = true } }))
	end)

	it("fileScopeReads and scanKeys survive a source that ends mid-token", function()
		assert.same({ 1 }, checks.fileScopeReads('x = L["a"] -- trailing comment, no newline'))
		assert.same({}, checks.fileScopeReads('--[[ never closed'))
		assert.same({}, checks.fileScopeReads('s = [[ never closed'))
		assert.same({}, checks.fileScopeReads('s = "never closed'))
	end)

	it("keyOrder lists assigned keys in source order, once each, and not comparisons", function()
		local src = table.concat({
			'L["b"] = "B"',
			'L[ "a" ]  = "A"',
			'L["b"] = "again"',
			'if L["c"] == nil then end',
			'print("not a key")',
		}, "\n")
		assert.same({ "b", "a" }, checks.keyOrder(src))
	end)
end)

describe("locale_checks: loading", function()
	it("loadLocaleFile returns the ns.Locales table and the source", function()
		local tbl, src = checks.loadLocaleFile(FIX .. "ns/deDE.lua", "Fixture", "deDE")
		assert.equal("Behalten", tbl["Kept"])
		assert.is_truthy(src:find("addon.Locales.deDE", 1, true))
	end)

	it("loadLocaleFile takes an extractor for another shape, and fails loudly when nothing matched", function()
		local tbl = checks.loadLocaleFile(FIX .. "ns/deDE.lua", "Fixture", "deDE",
			function(ns, code) return ns.Locales[code] end)
		assert.equal("Weg", tbl["Gone from English"])
		assert.has_error(function() checks.loadLocaleFile(FIX .. "ns/deDE.lua", "Fixture", "frFR") end)
		assert.has_error(function() checks.loadLocaleFile(FIX .. "missing.lua", "Fixture", "deDE") end)
	end)

	it("loadAny reads every shape: ns.Locales, a global table, RegisterLocale and NewLocale", function()
		assert.equal("Behalten", checks.loadAny(FIX .. "ns/deDE.lua", "deDE")["Kept"])
		assert.equal("Analyse", checks.loadAny(FIX .. "global/frFR.lua", "frFR")["tab_scan"])
		assert.equal("유지", checks.loadAny(FIX .. "libstub/koKR.lua", "koKR")["Kept"])
		assert.equal("Оставить", checks.loadAny(FIX .. "libstub/ruRU.lua", "ruRU", { addonName = "Fixture" })["Kept"])
	end)

	it("loadAny keeps the file's globals out of the real ones", function()
		checks.loadAny(FIX .. "global/enUS.lua", "enUS")
		assert.equal(nil, rawget(_G, "FIXTUREADDON"))
	end)

	it("loadAny fails loudly when the file registers no table for the code", function()
		-- koKR.lua returns early unless the client language is koKR, so asked as deDE it registers nothing.
		assert.has_error(function() checks.loadAny(FIX .. "libstub/koKR.lua", "deDE") end)
	end)
end)

describe("locale_checks: sync", function()
	it("quote writes a literal Lua reads back byte for byte, with three-digit control escapes", function()
		local s = 'a\\b "q" \n\r\t \1\224\167\168 x'
		local q = checks.quote(s)
		assert.equal(s, assert(loadstring("return " .. q))())
		assert.is_truthy(q:find("\\001", 1, true))
		assert.is_truthy(q:find("\224\167\168", 1, true))      -- UTF-8 stays readable
		assert.same({}, checks.shortEscapesBeforeNonAscii(q))
	end)

	it("diff lists missing keys in enUS order, then the rest sorted, plus stale keys and problems", function()
		local enUS = { a = "a", b = "b", c = "c", d = "d", ["p %s"] = "p %s" }
		local tbl = { b = "B", gone = "G", ["p %s"] = "P %d" }
		local report = checks.diff(enUS, tbl, { "c", "notInEnUS", "c", "a" }, "xxXX")
		assert.same({ "c", "a", "d" }, report.missing)
		assert.same({ "gone" }, report.stale)
		assert.equal(1, #report.problems)
		assert.is_truthy(report.problems[1]:find("xxXX: placeholders", 1, true))
		local plain = checks.diff({ a = "a" }, {})
		assert.same({ "a" }, plain.missing)
		assert.same({}, plain.problems)
	end)

	it("sync compares two files and formatDiff prints rows ready to paste", function()
		local report = checks.sync(FIX .. "ns/enUS.lua", FIX .. "ns/deDE.lua")
		assert.equal("deDE", report.code)
		assert.same({ "Zebra first", "Line one\nLine two" }, report.missing)
		assert.same({ "Gone from English" }, report.stale)
		assert.equal(1, #report.problems)
		local text = checks.formatDiff(report, report.code)
		assert.equal(table.concat({
			"-- deDE: 2 missing, 1 stale, 1 problem(s)",
			"",
			"-- MISSING: translate the English value of each row, then add it to the locale file.",
			'L["Zebra first"] = "Zebra first"',
			'L["Line one\\nLine two"] = "Line one\\nLine two"',
			"",
			"-- STALE: enUS no longer has these keys. Delete their rows from the locale file.",
			'L["Gone from English"]',
			"",
			"-- PROBLEMS: fix these rows.",
			'-- deDE: placeholders "s,d" differ from enUS "s" for key Open %s',
		}, "\n") .. "\n", text)
	end)

	it("sync reports a locale in step as nothing to do, and formatDiff says so in one line", function()
		local report = checks.sync(FIX .. "global/enUS.lua", FIX .. "global/frFR.lua")
		assert.same({}, report.missing)
		assert.same({}, report.stale)
		assert.same({}, report.problems)
		assert.equal("-- frFR: 0 missing, 0 stale, 0 problem(s)\n", checks.formatDiff(report, "frFR"))
	end)

	it("sync takes explicit codes, and formatDiff a table name and a non-string key", function()
		local report = checks.sync(FIX .. "libstub/koKR.lua", FIX .. "libstub/ruRU.lua",
			{ enCode = "koKR", code = "ruRU" })
		assert.same({}, report.missing)
		local text = checks.formatDiff({ missing = { 7 }, stale = {}, problems = {}, english = { [7] = "seven" } },
			"xxXX", "T")
		assert.is_truthy(text:find('T[7] = "seven"', 1, true))
	end)
end)
