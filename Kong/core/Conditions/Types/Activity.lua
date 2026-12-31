-- State predicates and event sources for the standard rule editor.
local _, addon = ...
local C = addon.Conditions
local secret, paused = C.IsSecretValue, C.PAUSED

-- Choices are regular child nodes. The first entry supplies the editor default.
local function Choices(kind, names)
    for _, name in ipairs(names) do
        C:RegisterParameter(name, {type = kind, value = name})
    end
end

local function Valid(event)
    if not C_EventUtils or not C_EventUtils.IsEventValid then return true end
    local ok, valid = pcall(C_EventUtils.IsEventValid, event)
    return ok and not secret(valid) and valid == true
end

-- Registration can still be refused after validation. Pause the rule (also
-- under Not) instead of inferring a negative state or starting a poll.
local function Listening(node, event)
    local listeners = C.EventListeners[event]
    return listeners and listeners[node]
end

local function Membership(category, kind)
    local grouped, raid
    if category then
        grouped = IsInGroup(category)
        raid = IsInRaid(category)
    else
        grouped = IsInGroup()
        raid = IsInRaid()
    end
    if secret(grouped) or secret(raid) then return paused end
    if kind == "Raid Group" then return not not raid end
    if kind == "Party Group" then return grouped and not raid or false end
    return grouped or raid or false
end

Choices("Group Type", {"Any Group", "Party Group", "Raid Group"})
C:RegisterParameter("In Group", {
    type = "Truth", category = "Unit", ParameterTypes = {"Group Type"},
    Events = {"GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD"},
    eventOnly = true, recheckOnSecretEvent = true,
    unavailableOnClient = not Valid("GROUP_ROSTER_UPDATE"),
    Call = function(self)
        if not IsInGroup or not IsInRaid or not Listening(self, "GROUP_ROSTER_UPDATE") then return paused end
        local kind = self.Parameters[1]:GetValue()
        local result = Membership(nil, kind)
        if result or not PARTY_CATEGORY_INSTANCE then return result end
        local ok, instance = pcall(Membership, PARTY_CATEGORY_INSTANCE, kind)
        return ok and instance or false
    end,
})

-- Each rule owns its timestamp. Event Occurred Recently handles the deadline.
-- Changing the filter cannot carry the previous selection's window across.
local selections = setmetatable({}, {__mode = "k"})
local function SampleEvent(self)
    local events = self:SelectEvents()
    local supported = false
    for _, event in ipairs(events) do
        if Listening(self, event) then supported = true break end
    end
    if not supported then return paused end
    local option = self.Parameters[1] and self.Parameters[1].name
    if selections[self] ~= option then
        selections[self] = option
        return -math.huge
    end
    return self.value
end

local function AvailableEvents(events)
    local result = {}
    for _, event in ipairs(events) do
        if Valid(event) then result[#result + 1] = event end
    end
    return result
end

local function DefaultEvents(self) return self.Events end
local function Stamp(self) self:SetValue(GetTime()) end
local function Pulse(name, events, kind, handler, selectEvents, activate)
    local available = AvailableEvents(events)
    C:RegisterParameter(name, {
        type = "Event", category = "Misc", value = -math.huge,
        ParameterTypes = kind and {kind}, Events = available,
        unavailableOnClient = #available == 0,
        SelectEvents = selectEvents or DefaultEvents, Call = SampleEvent,
        handlesSecretEventArguments = true, OnActivate = activate, OnEvent = handler or Stamp,
    })
end

Choices("Unit Change", {"Skip Loss", "Include Loss"})
local function UnitChanged(self, event)
    if self.Parameters[1]:GetValue() == "Skip Loss" then
        local unit = event == "PLAYER_TARGET_CHANGED" and "target" or "focus"
        local exists = C.ReadUnitExists(unit)
        if secret(exists) then return self:Pause() end
        if not exists then return end
    end
    Stamp(self)
end
Pulse("Target Changed", {"PLAYER_TARGET_CHANGED"}, "Unit Change", UnitChanged)
-- Era's generated event list also mentions focus, but Kong has no Focus Unit there.
Pulse("Focus Changed", C.Parameters["Focus Unit"] and {"PLAYER_FOCUS_CHANGED"} or {}, "Unit Change", UnitChanged)
Pulse("Reputation Changed", {"CHAT_MSG_COMBAT_FACTION_CHANGE"})

Choices("Zone Scope", {"Zone Only", "Include Subzones"})
local locations = setmetatable({}, {__mode = "k"})
local function ReadLocation(self, initial)
    local zone = GetRealZoneText and C.ReadOnce(GetRealZoneText, GetRealZoneText)
    local sub = GetSubZoneText and C.ReadOnce(GetSubZoneText, GetSubZoneText)
    -- Keep the last readable location across empty transition samples.
    -- A new subscription or a login must still seed its own baseline.
    if initial then locations[self] = nil end
    if secret(zone) or secret(sub) then
        locations[self] = nil
        return
    end
    if not zone or zone == "" then return end
    local old = locations[self]
    local changed = old and (zone ~= old.zone or
        (sub ~= old.sub and self.Parameters[1]:GetValue() == "Include Subzones"))
    local current = old or {}
    current.zone, current.sub = zone, sub
    locations[self] = current
    if not initial and changed then Stamp(self) end
end
local function ZoneEvent(self, event, login, reload)
    local initial = event == "PLAYER_ENTERING_WORLD" and
        (secret(login) or secret(reload) or login or reload)
    ReadLocation(self, initial)
end
local zoneEvents = {"ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS"}
if #AvailableEvents(zoneEvents) > 0 then zoneEvents[#zoneEvents + 1] = "PLAYER_ENTERING_WORLD" end
Pulse("Zone Changed", zoneEvents, "Zone Scope", ZoneEvent, nil, function(self) ReadLocation(self, true) end)

-- Incoming messages are independent of chat window filters. Select only the
-- requested event names, so neither the sender nor the message is needed.
local channels = {
    ["Whispers"] = {"CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER"},
    ["Party or Raid"] = {"CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
        "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER"},
    ["Guild Chat"] = {"CHAT_MSG_GUILD", "CHAT_MSG_OFFICER"},
}
local all = {}
local channelNames = {"Social Chat", "Whispers", "Party or Raid", "Guild Chat"}
Choices("Chat Channel", channelNames)
for i = 2, #channelNames do
    local name = channelNames[i]
    local list = AvailableEvents(channels[name])
    channels[name] = list
    C.Parameters[name].unavailableOnClient = #list == 0
    for _, event in ipairs(list) do all[#all + 1] = event end
end
channels["Social Chat"] = all
local function ChannelEvents(self)
    return channels[self.Parameters[1]:GetValue()] or self.Events
end
Pulse("Chat Activity", all, "Chat Channel", Stamp, ChannelEvents)

-- Blizzard indexes eleven inventory alerts independently of equipment slot IDs.
-- The durability frame may itself be hidden while a broken item is equipped.
Choices("Durability Alert", {"Broken", "Damaged or Broken"})
C:RegisterParameter("Equipment Damaged", {
    type = "Truth", category = "Misc", ParameterTypes = {"Durability Alert"},
    Events = AvailableEvents({"UPDATE_INVENTORY_ALERTS", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD"}),
    unavailableOnClient = not Valid("UPDATE_INVENTORY_ALERTS"),
    eventOnly = true, recheckOnSecretEvent = true,
    Call = function(self)
        if not GetInventoryAlertStatus or not Listening(self, "UPDATE_INVENTORY_ALERTS") then return paused end
        local warning = self.Parameters[1]:GetValue() == "Damaged or Broken"
        for index = 1, 11 do
            local status = GetInventoryAlertStatus(index)
            if secret(status) then return paused end
            if status == 2 or (warning and status == 1) then return true end
        end
        return false
    end,
})

-- Retail refreshes its Honor XP bar on this unit event. For Era and Forever
-- use the combat notification, independent of the client's XP bar support.
local function HonorEvent(self, event, unit)
    if event == "HONOR_XP_UPDATE" and (secret(unit) or unit ~= "player") then return end
    Stamp(self)
end
local honor = addon.Client.isRetail and Valid("HONOR_XP_UPDATE") and "HONOR_XP_UPDATE"
    or "CHAT_MSG_COMBAT_HONOR_GAIN"
Pulse("Honor Update", {honor}, nil, HonorEvent)
