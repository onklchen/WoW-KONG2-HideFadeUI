-- Register frame, cursor, interaction and player event conditions.
local _, addon = ...
local Conditions = addon.Conditions
local CanRead = addon.RegionAccess.CanRead

local isMainlineFamily = addon.Client.isMainline

local function eventStamp(self)
    self:SetValue(GetTime())
end

local function registerPulse(label, watched, filter)
    Conditions:RegisterParameter(label, {
        version = 2,
        type = "Event",
        category = "Misc",
        Events = watched,
        value = -math.huge,
        OnEvent = function(self, event, ...)
            if not filter or filter(event, ...) then eventStamp(self) end
        end,
    })
end

registerPulse("Chat Message Received", {
        "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE",
        "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY",
        "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
        "CHAT_MSG_RAID_WARNING", "CHAT_MSG_MONSTER_SAY",
        "CHAT_MSG_MONSTER_EMOTE", "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_WHISPER",
    })

registerPulse("Player Gained XP", {"PLAYER_XP_UPDATE"},
    function(_, unit) return unit == "player" end)

registerPulse("Player Gained Level", {"PLAYER_LEVEL_UP"})

local visibilityScratch = {}

local function ReadFrameVisibility(frame, visited)
    if frame.IsVisible then
        local shown = frame:IsVisible()
        if Conditions.IsSecretValue(shown) or type(shown) ~= "boolean" then return Conditions.PAUSED end
        if not shown then return false end
    end
    if frame.GetEffectiveAlpha then
        local alpha = frame:GetEffectiveAlpha()
        if Conditions.IsSecretValue(alpha) or type(alpha) ~= "number" then return Conditions.PAUSED end
        return alpha > 0
    end
    while frame do
        if visited[frame] then return Conditions.PAUSED end
        visited[frame] = true
        local shown = frame:IsShown()
        local alpha = frame:GetAlpha()
        if Conditions.IsSecretValue(shown) or Conditions.IsSecretValue(alpha)
            or type(shown) ~= "boolean" or type(alpha) ~= "number" then return Conditions.PAUSED end
        if not shown or alpha <= 0 then return false end
        frame = frame:GetParent()
        if Conditions.IsSecretValue(frame) or (frame ~= nil and not CanRead(frame)) then return Conditions.PAUSED end
    end
    return true
end

local missingFrames = setmetatable({}, {__mode = "k"})
local framePaths = setmetatable({}, {__mode = "k"})

local function SetFrameWaiting(node, missing)
    if missing == (missingFrames[node] == true) then return end
    missingFrames[node] = missing or nil
    if missing then
        Conditions:RegisterEvent("ADDON_LOADED", node)
        Conditions:SetPolling(node, true, 1)
    else
        Conditions:UnregisterEvent("ADDON_LOADED", node)
        Conditions:SetPolling(node, true)
    end
end

-- A paused child prevents the parent's Call from running. Retry the
-- resolver first, using the existing visibility driver rather than a timer.
local function RefreshVisibility(self)
    local input = self:GetParameter(1)
    local path = framePaths[input]
    if path then
        local frame, paused = input.value, input.paused
        local refresh = paused or frame == nil or self.paused
        if not refresh then
            if path.key ~= nil then
                local current = _G[path.key]
                refresh = Conditions.IsSecretValue(current) or not rawequal(current, frame)
            else
                refresh = GetTime() >= path.due
            end
        end
        if refresh then
            input:SetValue()
            if input.paused then
                if Conditions:IsActive(self) then SetFrameWaiting(self, true) end
                return
            end
            -- A changed or resumed child has already notified its parent.
            if paused or not rawequal(frame, input.value) then return end
        end
    end
    self:SetValue()
end

Conditions:RegisterParameter("Frame Is Visible", {
    version = 2,
    type = "Truth", category = "Misc",
    ParameterTypes = {"Frame"}, receivesUpdates = true,
    OnActivate = function(self)
        if self:GetParameter(1).paused then SetFrameWaiting(self, true) end
    end,
    OnDeactivate = function(self) SetFrameWaiting(self, false) end,
    OnUpdate = RefreshVisibility,
    OnEvent = RefreshVisibility,
    Call = function(self)
        local input = self:GetParameter(1)
        local frame = input:GetValue()
        local known = not input.paused and not Conditions.IsSecretValue(frame)
        if Conditions:IsActive(self) then SetFrameWaiting(self, known and frame == nil) end
        if not known then return Conditions.PAUSED end
        if frame == nil then return false end
        if not CanRead(frame) then return Conditions.PAUSED end
        local visited = visibilityScratch or {}
        visibilityScratch = nil
        local ok, visible = pcall(ReadFrameVisibility, frame, visited)
        for region in pairs(visited) do visited[region] = nil end
        visibilityScratch = visited
        if not ok then return Conditions.PAUSED end
        return visible
    end,
    IsValid = function(self)
        if self:GetParameter(1):GetValue() ~= nil then return true end
        return false, "Frame must not be empty"
    end,
})

Conditions:RegisterParameter("Cursor Is Holding Something", {
    version = 2, type = "Truth", category = "Misc",
    Events = {"ACTIONBAR_SHOWGRID", "CURSOR_CHANGED"},
    handlesSecretEventArguments = true,
    OnEvent = function(self)
        -- An item swap can transiently report an empty cursor. Read the
        -- settled state once, even if several events arrive in one frame.
        if not Conditions:Schedule(self, 0, function() self:SetValue() end, true) then
            self:SetValue()
        end
    end,
    Call = function()
        local kind = GetCursorInfo()
        if Conditions.IsSecretValue(kind) then return Conditions.PAUSED end
        return kind ~= nil
    end,
})

local unitStates = {
    { "Unit is Dead", UnitIsDead },
    { "Unit is Ghost", UnitIsGhost },
    { "Unit is Dead or Ghost", UnitIsDeadOrGhost },
}
for _, entry in ipairs(unitStates) do
    local predicate = entry[2]
    Conditions:RegisterParameter(entry[1], {
        version = 2, type = "Truth", category = "Unit",
        ParameterTypes = {"Unit"}, receivesUpdates = true,
        combatSensitive = false,
        Call = function(self)
            return predicate(self:GetParameter(1):GetValue())
        end,
    })
end

local npcEvents = {
    "PLAYER_TARGET_CHANGED", "GOSSIP_SHOW", "GOSSIP_CLOSED",
    "QUEST_COMPLETE", "QUEST_DETAIL", "QUEST_FINISHED", "QUEST_GREETING",
    "QUEST_PROGRESS", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
    "MERCHANT_SHOW", "MERCHANT_CLOSED", "TRAINER_SHOW", "TRAINER_CLOSED",
}
if isMainlineFamily then
    npcEvents[#npcEvents + 1] = "SHIPMENT_CRAFTER_OPENED"
    npcEvents[#npcEvents + 1] = "SHIPMENT_CRAFTER_CLOSED"
end
Conditions:RegisterParameter("Player is Interacting with NPC", {
    version = 2, type = "Truth", category = "Unit",
    Events = npcEvents,
    Call = function() return Conditions.ReadUnitExists("npc") end,
})

Conditions:RegisterParameter("Convert Text to Frame", {
    version = 2, type = "Frame", category = "Text",
    ParameterTypes = {"Text"},
    OnDeactivate = function(self) framePaths[self] = nil end,
    Call = function(self)
        local identifier = self:GetParameter(1):GetValue()
        if Conditions.IsSecretValue(identifier) or type(identifier) ~= "string" or identifier == "" then
            framePaths[self] = nil
            return nil
        end
        -- Keep only the current lookup, never its result, outside SavedVariables.
        local paths = addon.FramePath
        local path = framePaths[self]
        if not path or path.name ~= identifier then
            path = {name = identifier}
            if Conditions:IsActive(self) then framePaths[self] = path end
        end
        local object = _G[identifier]
        if Conditions.IsSecretValue(object) then return Conditions.PAUSED end
        if paths.IsRegion(object) then
            path.key = identifier
            return object
        end
        if (type(object) == "table" or type(object) == "userdata") and not CanRead(object, true) then
            return Conditions.PAUSED
        end
        if path.resolve == nil then
            local resolve, _, key = paths.SavedResolver(identifier)
            path.resolve, path.globalKey = resolve or false, key
        end
        if not path.resolve then return nil end
        path.key, path.due = path.globalKey, GetTime() + 1
        local resolved, problem = path.resolve()
        if problem == paths.Unreadable then return Conditions.PAUSED end
        if paths.IsRegion(resolved) then return resolved end
    end,
})
