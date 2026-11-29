-- The version stamps the docs print, asserted against the stamps the loaded library actually carries.
--
-- Why: the core MINOR and the three satellite stamps are written in the .lua files, README.md and
-- docs/Curseforge_Description.html, with nothing tying them together. A MINOR bump that forgets one
-- doc publishes a wrong stamp, and a consumer reading the page to decide whether its embedded copy is
-- current gets the wrong answer (self-audit, inbox 1508f825, finding 2).
local H = dofile("Tests/llo_helpers.lua")
local lib = H.lib

local function readFile(path)
	local f = assert(io.open(path, "r"), "cannot read " .. path)
	local s = f:read("*a")
	f:close()
	return s
end

-- What the loaded library says. Every one must be a number, or the doc check below is comparing
-- against nothing.
local stamps = {
	MINOR        = LibStub.minors["LibLocaleOverride-1.0"],
	_aceguiMinor = lib._aceguiMinor,
	_rtlMinor    = lib._rtlMinor,
	_namesMinor  = lib._namesMinor,
}

-- How each doc writes a stamp: README in Markdown (`MINOR` **18**, `_rtlMinor` 3), the CurseForge
-- page in HTML (<code>MINOR</code> 18).
local docs = {
	["README.md"] = function(text, name)
		return text:match("`" .. name .. "`%s*%**(%d+)")
	end,
	["docs/Curseforge_Description.html"] = function(text, name)
		return text:match("<code>" .. name .. "</code>%s*(%d+)")
	end,
}

describe("documented version stamps", function()
	for name, value in pairs(stamps) do
		it(name .. " is loaded as a number", function()
			assert.is_number(value)
		end)
	end

	for path, find in pairs(docs) do
		local text = readFile(path)
		for name, value in pairs(stamps) do
			it(path .. " states the loaded " .. name, function()
				local written = find(text, name)
				assert(written, path .. " does not state " .. name)
				assert.equal(value, tonumber(written))
			end)
		end
	end
end)
