-- Share taxi and map observations across travel conditions.
local _, addon = ...
local Conditions = addon.Conditions
local CanRead = addon.RegionAccess.CanRead
local clients = {}
local flying, mapOpen
local probeUntil = 0
local events = {
    "PLAYER_ENTERING_WORLD", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED",
    "UNIT_FLAGS", "TAXIMAP_OPENED", "TAXIMAP_CLOSED",
}
local watcher = {eventOnly = true}

local function ReadTaxi()
    if not addon.Client.capabilities.taxi then return nil end
    local ok, value = pcall(UnitOnTaxi, "player")
    if not ok or Conditions.IsSecretValue(value) or type(value) ~= "boolean" then return nil end
    return value
end

local function ReadMap()
    for _, name in ipairs({"TaxiFrame", "FlightMapFrame"}) do
        local frame = _G[name]
        if Conditions.IsSecretValue(frame) or (frame ~= nil and not CanRead(frame)) then return nil end
        if frame and frame.IsShown then
            local ok, shown = pcall(frame.IsShown, frame)
            if not ok or Conditions.IsSecretValue(shown) then return nil end
            if shown then return true end
        end
    end
    return false
end

local function Refresh()
    local needsTaxi = false
    for condition in pairs(clients) do
        if condition.travelKind ~= "map" then needsTaxi = true; break end
    end
    local current
    if needsTaxi then current = ReadTaxi() end
    flying = current
    for condition in pairs(clients) do
        condition:SetValue()
    end
    if next(clients) and needsTaxi and (current == true or GetTime() < probeUntil) then
        Conditions:Schedule(watcher, 0.25, Refresh)
    end
end

function watcher:OnEvent(event, unit)
    if event == "UNIT_FLAGS" and unit ~= "player" then return end
    if event == "TAXIMAP_OPENED" then mapOpen = true
    elseif event == "TAXIMAP_CLOSED" then mapOpen = false
    elseif event == "PLAYER_ENTERING_WORLD" then mapOpen = ReadMap() end
    if event == "PLAYER_CONTROL_LOST" or event == "TAXIMAP_CLOSED" then
        probeUntil = GetTime() + 3
    end
    Refresh()
end

function watcher:Pause()
    flying = nil
    for condition in pairs(clients) do
        if condition.travelKind == "taxi" then condition:Pause() end
    end
end

local function Activate(self)
    local first = not next(clients)
    if first then
        flying, mapOpen = ReadTaxi(), ReadMap()
        for _, event in ipairs(events) do Conditions:RegisterEvent(event, watcher) end
    end
    local hadTaxi = false
    for condition in pairs(clients) do
        if condition.travelKind ~= "map" then hadTaxi = true; break end
    end
    clients[self] = true
    if first or (not hadTaxi and self.travelKind ~= "map") then
        flying = ReadTaxi()
        Refresh()
    end
end

local function Deactivate(self)
    clients[self] = nil
    if next(clients) then
        for condition in pairs(clients) do
            if condition.travelKind ~= "map" then return end
        end
        Conditions:CancelScheduled(watcher)
        flying, probeUntil = nil, 0
        return
    end
    for _, event in ipairs(events) do Conditions:UnregisterEvent(event, watcher) end
    Conditions:CancelScheduled(watcher)
    flying, mapOpen, probeUntil = nil, nil, 0
end

for _, definition in ipairs({
    {"Player Is On Taxi", "taxi"},
    {"Taxi Map Is Open", "map"},
}) do
    Conditions:RegisterParameter(definition[1], {
        type = "Truth", category = "Travel",
        travelKind = definition[2],
        unavailable = not addon.Client.capabilities.timers
            or (definition[2] == "taxi" and not addon.Client.capabilities.taxi),
        OnActivate = Activate, OnDeactivate = Deactivate,
        Call = function(self)
            if self.travelKind == "taxi" then
                if flying == nil then return Conditions.PAUSED end
                return flying
            end
            if mapOpen == nil then return Conditions.PAUSED end
            return mapOpen
        end,
    })
end
