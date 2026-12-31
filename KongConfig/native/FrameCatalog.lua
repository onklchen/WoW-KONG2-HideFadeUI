-- Register known frame paths and searchable labels by client.
local _, UI = ...
local M = UI.Model
local api, client = M.api, M.lib.Client
local C = {entries = {}, suggestions = {}}
UI.FrameCatalog = C

local byPath = {}

-- Field-only aliases stay out of automatic suggestions and picker boundaries.
C.fieldHints = {}
for i = 1, 6 do
    C.fieldHints[i] = {trigger = "private", key = "debuffframeprivateauraanchor" .. i,
        path = "DebuffFrame.privateAuraAnchor" .. i}
end

function C.Fold(text)
    return (text:lower():gsub("[^%w\128-\255]", ""))
end

function C.Query(text)
    local query = {key = C.Fold(text), words = {}}
    for word in text:lower():gmatch("[%w\128-\255]+") do
        query.words[#query.words + 1] = word
    end
    return query
end

function C.Rank(text, query)
    if query.key == "" then return end
    if text == query.key then return 0 end
    local at = text:find(query.key, 1, true)
    if at then return at == 1 and 1 or 2 end
    if #query.words < 2 then return end
    for _, word in ipairs(query.words) do
        if not text:find(word, 1, true) then return end
    end
    return 3
end

function C.Match(entry, query)
    local best
    for _, key in ipairs(entry.keys) do
        local rank = C.Rank(key, query)
        if rank == 0 then return rank end
        if rank and (not best or rank < best) then best = rank end
    end
    return best
end

function C.Find(path, region, name)
    local entry = path and byPath[path]
    if entry then return entry end
    entry = name and byPath[name]
    if entry and region and api.ResolvePath(entry.path) == region then return entry end
end

-- Register paths in preference order. Only entries with a suggestion group
-- compete for space when the search field is empty.
local function Register(popularity, rows)
    for _, row in ipairs(rows) do
        local name, path, aliases, group = unpack(row)
        local entry = {name = name, path = path, popularity = popularity,
            order = #C.entries + 1, group = group, keys = {C.Fold(name), C.Fold(path)}}
        for alias in aliases:gmatch("[^|]+") do
            entry.keys[#entry.keys + 1] = C.Fold(alias)
        end
        C.entries[#C.entries + 1] = entry
        byPath[api.PathKey(path)] = entry
        byPath[path] = entry
        if group then C.suggestions[#C.suggestions + 1] = entry end
    end
end

Register(4, {
    {"Player Frame", "PlayerFrame", "player unit frame|self frame", "player"},
    {"Target Frame", "TargetFrame", "target unit frame", "target"},
    {"Focus Frame", "FocusFrame", "focus unit frame", "focus"},
    {"Pet Frame", "PetFrame", "pet unit frame|companion frame", "pet"},
    {"Raid-Style Party Frames", "CompactPartyFrame", "party frames|party raid frames|group frames", "party"},
    {"Party Frames", "PartyFrame", "group frames|party unit frames", "party"},
    {"Player Cast Bar", "PlayerCastingBarFrame", "cast bar|casting bar|spell cast bar|CastingBarFrame", "cast"},
})

Register(3, {
    {"Main Action Bar", "MainActionBar", "action bar|action bar 1|bar 1|main bar", "action"},
    {"Minimap", "Minimap", "mini map|map surface", "minimap"},
    {"Raid Frames", "CompactRaidFrameContainer", "raid unit frames|raid group frames", "raid"},
    {"Quest Tracker", client.isClassicEra and "QuestWatchFrame" or "ObjectiveTrackerFrame",
        "objective tracker|quest watch|quest log tracker|quest objectives|ObjectiveTrackerFrame|QuestWatchFrame", "quests"},
    {"Main Chat Window", "ChatFrame1", "chat|chat window|general chat", "chat"},
    {"Buffs", "BuffFrame", "buff icons|player buffs|beneficial auras", "buffs"},
    {"Debuffs", "DebuffFrame", "debuff icons|player debuffs|harmful auras", "debuffs"},
    {"Micro Menu", "MicroMenu", "micro bar|micro buttons|menu buttons", "micro"},
    {"Bag Bar", "BagsBar", "bags|bag buttons|backpack bar", "bags"},
    {"Experience Bar", "MainStatusTrackingBarContainer", "xp bar|exp bar|main progress bar|experience", "progress"},
    {"Secondary Progress Bar", "SecondaryStatusTrackingBarContainer", "reputation bar|rep bar|honor bar"},
    {"Progress Bars", "StatusTrackingBarManager", "xp and reputation|xp and honor|xp bar|experience bar|status tracking bars"},
    {"Minimap and Surrounding UI", "MinimapCluster", "minimap cluster|full minimap|minimap buttons"},
    {"Action Bar 2", "MultiBarBottomLeft", "bar 2|bottom left bar"},
    {"Action Bar 3", "MultiBarBottomRight", "bar 3|bottom right bar"},
    {"Action Bar 4", "MultiBarRight", "bar 4|right bar"},
    {"Action Bar 5", "MultiBarLeft", "bar 5|second right bar|left bar"},
    {"Action Bar 6", "MultiBar5", "bar 6"},
    {"Action Bar 7", "MultiBar6", "bar 7"},
    {"Action Bar 8", "MultiBar7", "bar 8"},
    {"Stance Bar", "StanceBar", "form bar|shapeshift bar|stance action bar"},
    {"Pet Action Bar", "PetActionBar", "pet bar|pet abilities"},
})

if client.isClassicEra then
    for index = 1, 5 do
        Register(3, {{"Boss " .. index .. " Frame", "Boss" .. index .. "TargetFrame", "boss frames|boss unit frames"}})
    end
else
    Register(3, {{"Boss Frames", "BossTargetFrameContainer", "boss unit frames|boss target frames"}})
end

if client.isMainline then
    Register(3, {
        {"Essential Cooldowns", "EssentialCooldownViewer", "cooldown manager|CDM|CDM essentials", "cooldowns"},
        {"Utility Cooldowns", "UtilityCooldownViewer", "cooldown manager|CDM|CDM utility", "cooldowns"},
        {"Tracked Buff Icons", "BuffIconCooldownViewer", "cooldown manager|CDM|CDM buff icons", "cooldowns"},
        {"Tracked Buff Bars", "BuffBarCooldownViewer", "cooldown manager|CDM|CDM buff bars", "cooldowns"},
        {"Blizzard Damage Meter", "DamageMeter", "damage meter|dps meter|dps tracker", "damage"},
    })
    Register(2, {
        {"Arena Enemy Frames", "CompactArenaFrame", "arena frames|arena opponents|arena unit frames"},
        {"Arena Enemy Frame Container", "ArenaEnemyFramesContainer", "arena frames|arena opponents|arena unit frames"},
        {"Totem Frame", "TotemFrame", "totem icons|totem timer|totem timers|totems"},
    })
elseif client.isClassicEra then
    Register(2, {{"Arena Enemy Frames", "ArenaEnemyFrames", "arena frames|arena opponents|arena unit frames"}})
end

Register(2, {
    {"Raid Manager", "CompactRaidFrameManager", "raid control|raid controls|raid control tab"},
    {"Chat Input", "ChatFrame1EditBox", "chat edit box|chat input box|chat text entry"},
})

if client.isForever then
    Register(2, {
        {"Totem Action Bar", "MultiCastActionBarFrame", "totem bar|shaman bar|totems"},
        {"Main-Hand Swing Timer", "SwingTimerMainHandFrame", "swing timer|main hand timer"},
        {"Off-Hand Swing Timer", "SwingTimerOffHandFrame", "swing timer|off hand timer"},
        {"Ranged Swing Timer", "SwingTimerRangedFrame", "swing timer|ranged attack timer"},
    })
end

Register(1, {
    {"Target of Target", "TargetFrameToT", "tot|target of target frame"},
    {"Focus Target", "FocusFrameToT", "focus target frame"},
    {"Pet Cast Bar", "PetCastingBarFrame", "pet casting bar|pet spell cast"},
    {"Queue Status Button", client.isClassicEra and "MiniMapBattlefieldFrame" or "QueueStatusButton",
        "queue eye|queue icon|battleground queue"},
    {"Durability Doll", "DurabilityFrame", "durability indicator|broken gear icon"},
    {"Possess Bar", "PossessActionBar", "possess action bar|mind control bar"},
    {"Vehicle Action Bar", "OverrideActionBar", "vehicle bar|override action bar"},
    {"Leave Vehicle Button", "MainMenuBarVehicleLeaveButton", "exit vehicle|vehicle exit"},
    {"Extra Action Button", "ExtraActionButton1", "extra ability|boss button|encounter button"},
    {"Top-Center Objective Widgets", "UIWidgetTopCenterContainerFrame", "battleground score|objective widgets"},
    {"Widgets Below Minimap", "UIWidgetBelowMinimapContainerFrame", "minimap widgets|zone widgets"},
    {"Alternate Power Bar", "PlayerPowerBarAlt", "alternate resource bar|encounter resource|alt power"},
    {"Minimap Zone Name", client.isClassicEra and "MinimapZoneTextButton" or "MinimapCluster.ZoneTextButton",
        "zone text|zone name|minimap zone text"},
    {"Minimap Tracking", client.isClassicEra and "MiniMapTracking" or "MinimapCluster.Tracking.Button",
        "tracking button|tracking menu|tracking icon"},
    {"Minimap Mail Icon", client.isClassicEra and "MiniMapMailFrame" or "MinimapCluster.IndicatorFrame.MailFrame",
        "mail indicator|new mail icon"},
    {"Minimap Clock", "TimeManagerClockButton", "clock|time manager"},
})

if client.isMainline then
    Register(1, {
        {"Minimap Day/Night Indicator", "MinimapCluster.DielFrame", "diel|sun|moon|day night"},
        {"Addon Compartment", "AddonCompartmentFrame", "minimap addons|addon buttons"},
        {"Personal Resource Display", "PersonalResourceDisplayFrame", "prd|personal resource bar|personal health bar"},
        {"Zone Ability Button", "ZoneAbilityFrame", "zone ability|zone action button"},
        {"Vehicle Seat Indicator", "VehicleSeatIndicator", "vehicle seats|seat indicator"},
        {"Encounter Bar", "EncounterBar", "encounter resource|encounter power"},
        {"Breath and Fatigue Timers", "MirrorTimerContainer", "breath timer|fatigue timer|mirror timers"},
        {"Talking Head", "TalkingHeadFrame", "npc portrait|npc dialog"},
    })
elseif client.isClassicEra then
    for index = 1, 3 do
        Register(1, {{"Breath / Fatigue Timer " .. index, "MirrorTimer" .. index, "breath timer|fatigue timer|mirror timers"}})
    end
end

if client.isForever then
    Register(1, {
        {"Controller Action Bars", "GamepadMainActionBarFrame", "gamepad bars|controller bars"},
        {"Controller Button Prompts", "GamepadPersistentInputLegend", "gamepad prompts|controller legend|gamepad legend"},
        {"Controller Aim Dot", "GamepadReticle", "gamepad reticle|controller reticle|crosshair"},
    })
end
