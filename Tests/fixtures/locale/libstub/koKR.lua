-- Fixture for Tests/locale_checks_spec.lua: registered through LibLocaleOverride, guarded on the
-- client language the way an AceLocale-era file is.
if GetLocale() ~= "koKR" then return end
LibStub("LibLocaleOverride-1.0"):RegisterLocale("Fixture", "koKR", {
	["Kept"] = "유지",
})
