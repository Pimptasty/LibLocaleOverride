-- Fixture for Tests/locale_checks_spec.lua: the ns.Locales shape (TOGTools).
local _, addon = ...
addon.Locales = addon.Locales or {}
local L = {}
addon.Locales.enUS = L

L["Zebra first"] = "Zebra first"
L["Open %s"] = "Open %s"
L["Line one\nLine two"] = "Line one\nLine two"
L["Kept"] = "Kept"
L["Zebra first"] = "Zebra first"
