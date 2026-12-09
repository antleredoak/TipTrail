-- luacheck settings for TipTrail (https://github.com/lunarmodules/luacheck)
std = "lua51"
max_line_length = false
exclude_files = { "tests/" }

-- What the addon sets: its saved variables and its slash command.
globals = {
	"TipTrailDB",
	"SLASH_TIPTRAIL1",
	"SLASH_TIPTRAIL2",
	"SlashCmdList",
}

-- What it reads from the game.
read_globals = {
	"AddonCompartmentFrame", "C_AddOns", "C_Item", "C_Map", "C_Spell", "C_Texture", "C_Timer", "ColorPickerFrame",
	"CreateFrame", "EditModeManagerFrame", "Enum", "GameTooltip", "GameTooltip_SetDefaultAnchor", "GetCursorPosition", "GetRealmName", "UnitName",
	"GetLootSlotInfo", "GetLootSlotLink", "GetLootSourceInfo", "GetMinimapShape", "GetNumLootItems", "GetTime",
	"InCombatLockdown", "IsFishingLoot", "MinimalSliderWithSteppersMixin", "Minimap", "PlaySound", "SOUNDKIT",
	"SharedTooltip_SetBackdropStyle", "TooltipDataProcessor", "UIParent", "UISpecialFrames", "UnitCreatureType",
	"UnitGUID", "UnitLevel", "geterrorhandler", "hooksecurefunc", "issecretvalue", "strtrim", "time",
	"tinsert",
}
