-- Detect the client family and expose supported capabilities.
local _, addon = ...
local client = {}
addon.Client = client

local mainlineProject = WOW_PROJECT_MAINLINE ~= nil and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE
local foreverProject = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
local legacyForever = false
if mainlineProject and not foreverProject then
    -- Older Forever clients shared the Mainline project ID. Use runtime data
    -- so a Retail installation of the same package stays Retail.
    local interface = type(GetBuildInfo) == "function" and select(4, GetBuildInfo())
    if type(interface) == "number" then
        legacyForever = interface >= 16000 and interface < 17000
    else
        legacyForever = C_GameRules ~= nil and type(C_GameRules.GetForeverExperiencePreset) == "function"
    end
end
client.isForever = foreverProject or legacyForever
client.isMainline = client.isForever or mainlineProject
client.isRetail = client.isMainline and not client.isForever
client.isClassicEra = WOW_PROJECT_CLASSIC ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CLASSIC
client.projectID = WOW_PROJECT_ID
client.name = client.isForever and "Forever" or client.isRetail and "Retail"
    or client.isClassicEra and "Classic Era" or "Classic"
client.capabilities = {
    secretValues = type(issecretvalue) == "function",
    curves = C_CurveUtil ~= nil and type(C_CurveUtil.CreateCurve) == "function",
    healthPercent = type(UnitHealthPercent) == "function",
    powerPercent = type(UnitPowerPercent) == "function",
    questObjectives = C_QuestLog ~= nil and type(C_QuestLog.GetQuestObjectives) == "function",
    timers = C_Timer ~= nil and (type(C_Timer.NewTimer) == "function" or type(C_Timer.After) == "function"),
    taxi = type(UnitOnTaxi) == "function",
}

local caps = client.capabilities
local step = client.isMainline and caps.curves and Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step ~= nil
caps.healthCurve = step and caps.healthPercent or false
caps.powerCurve = step and caps.powerPercent or false

-- Content support, not character availability. Mainline enums alone also contain
-- resources absent from Forever, so they cannot be the only capability check.
local introduced = {[0] = 0, [1] = 0, [2] = 0, [3] = 0, [4] = 0,
    [5] = 2, [6] = 2, [7] = 3, [8] = 3, [9] = 3, [10] = 3,
    [11] = 6, [12] = 4, [13] = 6, [16] = 6, [17] = 6, [18] = 6, [19] = 9}
local expansion = client.isRetail and math.huge or 0
if not client.isMainline and not client.isClassicEra then
    if type(GetClassicExpansionLevel) == "function" then
        local ok, value = pcall(GetClassicExpansionLevel)
        if ok and type(value) == "number" then expansion = value end
    elseif WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC then expansion = 1 end
end
if expansion == 0 and not client.isMainline and not client.isClassicEra then
    for name, level in pairs({WOW_PROJECT_WRATH_CLASSIC = 2, WOW_PROJECT_CATACLYSM_CLASSIC = 3, WOW_PROJECT_MISTS_CLASSIC = 4}) do
        if _G[name] and WOW_PROJECT_ID == _G[name] then expansion = level end
    end
end
local enumPowers
if Enum and type(Enum.PowerType) == "table" then
    enumPowers = {}
    for _, value in pairs(Enum.PowerType) do if type(value) == "number" then enumPowers[value] = true end end
end
function client.SupportsPower(power)
    if type(issecretvalue) == "function" and issecretvalue(power) then return false end
    return type(power) == "number" and introduced[power] ~= nil and introduced[power] <= expansion
        and (not enumPowers or enumPowers[power] == true) and not (client.isRetail and power == 18)
end
