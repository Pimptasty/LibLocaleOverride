-- Fixture for Tests/locale_checks_spec.lua: a translation one English change behind.
local _, addon = ...
addon.Locales = addon.Locales or {}
local L = {}
addon.Locales.deDE = L

L["Kept"] = "Behalten"
L["Open %s"] = "Öffnen %s %d"
L["Gone from English"] = "Weg"
