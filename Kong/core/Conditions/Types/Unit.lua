-- Register unit selectors and predicates for resources, combat and casting.
local _, addon = ...
local Conditions = addon.Conditions

local CATEGORY = "Unit"
local IsSecret = Conditions.IsSecretValue
local PAUSED = Conditions.PAUSED

local function SafeRatio(current, maximum)
    if IsSecret(current) or IsSecret(maximum) then return PAUSED end
    if type(current) ~= "number" or type(maximum) ~= "number" or maximum <= 0 then
        return PAUSED
    end
    return current / maximum
end

local isModern = addon.Client.isMainline

-- Refresh unit identity/existence predicates when the referenced unit changes.
-- Events are shared by the condition engine (not registered once per region).
-- Only use events known on the respective client: missing event registration
-- otherwise starts a fallback OnUpdate in the condition engine.
local unitReferenceEvents = {
    "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT",
    "UNIT_PET", "GROUP_ROSTER_UPDATE", "UNIT_TARGET",
}
if isModern or WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC then
    unitReferenceEvents[#unitReferenceEvents + 1] = "PLAYER_FOCUS_CHANGED"
end
if isModern then
    unitReferenceEvents[#unitReferenceEvents + 1] = "ARENA_OPPONENT_UPDATE"
    unitReferenceEvents[#unitReferenceEvents + 1] = "INSTANCE_ENCOUNTER_ENGAGE_UNIT"
end

-- An event can change a unit's identity even though its UnitToken string stays
-- the same. Limit recomputation to tokens that may be affected by the event.
local function UnitReferenceChanged(token, event, unit)
    if IsSecret(token) or type(token) ~= "string" then return false end
    if event == "PLAYER_ENTERING_WORLD" then return true end
    if event == "PLAYER_TARGET_CHANGED" then
        return token:sub(1, 6) == "target"
    elseif event == "PLAYER_SOFT_ENEMY_CHANGED" then
        return token:sub(1, 9) == "softenemy"
    elseif event == "PLAYER_FOCUS_CHANGED" then
        return token:sub(1, 5) == "focus"
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        return token:sub(1, 9) == "mouseover"
    elseif event == "GROUP_ROSTER_UPDATE" then
        return token:sub(1, 5) == "party" or token:sub(1, 4) == "raid"
    elseif event == "UNIT_PET" then
        if unit == "player" then return token:sub(1, 3) == "pet" end
        -- Group pet tokens are partypetN/raidpetN, not partyNpet.
        if type(unit) == "string" then
            local index = unit:match("^party(%d+)$")
            if index then
                local petToken = "partypet"..index
                if token == petToken or token:sub(1, #petToken + 6) == petToken.."target" then
                    return true
                end
            end
            index = unit:match("^raid(%d+)$")
            if index then
                local petToken = "raidpet"..index
                if token == petToken or token:sub(1, #petToken + 6) == petToken.."target" then
                    return true
                end
            end
        end
        return false
    elseif event == "UNIT_TARGET" then
        if type(unit) ~= "string" then return false end
        -- Includes targettarget, party1target and deeper target chains.
        return token:sub(1, #unit + 6) == unit.."target"
    elseif event == "ARENA_OPPONENT_UPDATE" then
        return token:sub(1, 5) == "arena"
    elseif event == "INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
        return token:sub(1, 4) == "boss"
    end
    return false
end

local function RecheckUnitReferences(self, event, unit)
    for _, parameter in ipairs(self.Parameters or {}) do
        if UnitReferenceChanged(parameter:GetValue(), event, unit) then
            self:SetValue()
            return
        end
    end
end

local function ReadPublicMaximum(value)
    if IsSecret(value) or type(value) ~= "number" then return PAUSED end
    if value ~= value or value == math.huge or value == -math.huge or value < 0 then
        return PAUSED
    end
    return value
end

local function PlayerOnlyMaximum(self, unitPosition)
    local parameter = self.Parameters and self.Parameters[unitPosition]
    local unit = parameter and parameter:GetValue()
    if IsSecret(unit) then return false end
    return unit == "player"
end


Conditions:RegisterParameter("Player", {
    version = 2,
    type = "Unit",
    category = CATEGORY,
    value = "player",
})
Conditions:SetTypeDefault("Unit", "Player")

Conditions:RegisterParameter("Target", {
    version = 2,
    type = "Unit",
    category = CATEGORY,
    value = "target",
    recheckOnSecretEvent = true,
    refireOnSecretEvent = true,
    Events = {"PLAYER_TARGET_CHANGED"},
    OnEvent = function(self)
        self:FireValueChanged()
    end,
})

if isModern then
    Conditions:RegisterParameter("Soft Enemy", {
        type = "Unit",
        category = CATEGORY,
        value = "softenemy",
        Events = {"PLAYER_SOFT_ENEMY_CHANGED"},
        OnEvent = function(self)
            self:FireValueChanged()
        end,
    })
end

Conditions:RegisterParameter("Pet", {
    version = 2,
    type = "Unit",
    category = CATEGORY,
    value = "pet",
})

Conditions:RegisterParameter("Mouseover Unit", {
    version = 2,
    type = "Unit",
    category = CATEGORY,
    value = "mouseover",
    recheckOnSecretEvent = true,
    refireOnSecretEvent = true,
    Events = {"UPDATE_MOUSEOVER_UNIT"},
    OnEvent = function(self)
        self:FireValueChanged()
    end,
})

local function ValidUnitIndex(self)
    local index = self:GetParameter(1):GetValue()
    local maximum = self.indexLimit
    if not IsSecret(index) and type(index) == "number"
        and index >= 1 and index <= maximum and index == math.floor(index) then return true end
    return false, "Enter a whole number from 1 to " .. maximum
end

local function InitUnitIndex(self, create)
    self:SetParameter(1, create("User-Entered Number", 1))
end

Conditions:RegisterParameter("Party Member", {
    version = 2,
    indexLimit = 4,
    type = "Unit",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
    },

    Call = function(self)
        return "party"..self.Parameters[1]:GetValue()
    end,

    Init = InitUnitIndex,
    IsValid = ValidUnitIndex,
})

Conditions:RegisterParameter("Pet of Party Member", {
    version = 2,
    indexLimit = 4,
    type = "Unit",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
    },

    Call = function(self)
        return "partypet"..self.Parameters[1]:GetValue()
    end,

    Init = InitUnitIndex,
    IsValid = ValidUnitIndex,
})

Conditions:RegisterParameter("Raid Member", {
    version = 2,
    indexLimit = 40,
    type = "Unit",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
    },

    Call = function(self)
        return "raid"..self.Parameters[1]:GetValue()
    end,

    Init = InitUnitIndex,
    IsValid = ValidUnitIndex,
})

Conditions:RegisterParameter("Pet of Raid Member", {
    version = 2,
    indexLimit = 40,
    type = "Unit",
    category = CATEGORY,
    ParameterTypes = {
        "Number",
    },

    Call = function(self)
        return "raidpet"..self.Parameters[1]:GetValue()
    end,

    Init = InitUnitIndex,
    IsValid = ValidUnitIndex,
})

Conditions:RegisterParameter("Target of Unit", {
    version = 4,
    type = "Unit",
    category = CATEGORY,
    recheckOnSecretEvent = true,
    refireOnSecretEvent = true,
    Events = {"UNIT_TARGET"},
    ParameterTypes = {
        "Unit",
    },

    Init = function(self, create)
        self:SetParameter(1, create("Target"))
    end,

    Call = function(self)
        return self.Parameters[1]:GetValue().."target"
    end,

    OnEvent = function(self, _, unit)
        if unit == self.Parameters[1]:GetValue() then
            self:FireValueChanged()
        end
    end,
})

-- Count subscribed expressions, not frames. The count is only a shortcut
-- for a lone consumer. ReadOnce still separates every argument combination.
local readers = {}
local function StartReading(self)
    readers[self.name] = (readers[self.name] or 0) + 1
end
local function StopReading(self)
    readers[self.name] = readers[self.name] - 1
end

-- The prefix identifies the API and any fixed arguments, such as Player.
local function ReadUnit(self, prefix, read, unit, ...)
    if readers[self.name] == 1 then return read(unit, ...) end
    return Conditions.ReadOnce(prefix .. unit, read, unit, ...)
end

Conditions:RegisterParameter("Unit Name", {
    combatSensitive = true,
    version = 2,
    type = "Text",
    category = CATEGORY,
    ParameterTypes = {
        "Unit",
    },
    Events = {"UNIT_PET", "UNIT_NAME_UPDATE", "PLAYER_ENTERING_WORLD"},
    recheckOnSecretEvent = true,
    OnEvent = function(self, event, unit)
        local token = self.Parameters[1]:GetValue()
        if IsSecret(token) then return self:Pause() end
        if (event == "UNIT_NAME_UPDATE" and unit == token)
            or UnitReferenceChanged(token, event, unit) then
            self:SetValue()
        end
    end,

    Call = function(self)
        local unit = self.Parameters[1]:GetValue()
        if IsSecret(unit) or type(unit) ~= "string" or (isModern and unit ~= "player" and unit ~= "pet") then
            return PAUSED
        end
        -- Only the first return value belongs to the text condition.
        return (UnitName(unit))
    end,
    IsValid = function(self)
        if not isModern then return true end
        local unit = self.Parameters[1] and self.Parameters[1]:GetValue()
        if not IsSecret(unit) and (unit == "player" or unit == "pet") then
            return true
        end
        return false, "Only Player and Pet are supported on Retail/Forever"
    end,
})

Conditions:RegisterParameter("Unit in Combat", {
    version = 2,
    type = "Truth",
    category = CATEGORY,
    Events = {"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"},

    Call = function(self)
        return not not InCombatLockdown()
    end,

    OnEvent = function(self, event)
        self:SetValue(event == "PLAYER_REGEN_DISABLED")
    end,
})

Conditions:RegisterParameter("Unit is Resting", {
    version = 3,
    type = "Truth",
    category = CATEGORY,
    Events = {"PLAYER_UPDATE_RESTING", "PLAYER_ENTERING_WORLD"},

    Call = function(self)
        local resting = IsResting()
        if IsSecret(resting) then return PAUSED end
        return not not resting
    end,
})

local castEvents = {
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
}
local playerCastStarts = {
    UNIT_SPELLCAST_START = "cast",
    UNIT_SPELLCAST_CHANNEL_START = "channel",
    UNIT_SPELLCAST_EMPOWER_START = "empower",
}
local playerCastStops = {
    UNIT_SPELLCAST_STOP = "cast",
    UNIT_SPELLCAST_CHANNEL_STOP = "channel",
    UNIT_SPELLCAST_EMPOWER_STOP = "empower",
    UNIT_SPELLCAST_INTERRUPTED = true,
}
local playerCastFailures = {
    UNIT_SPELLCAST_FAILED = true,
    UNIT_SPELLCAST_FAILED_QUIET = true,
}
local playerCast
local castObservers = {}
local castSubscriptions = {}

local function RecordPlayerCast(event, guid)
    if event == "PLAYER_ENTERING_WORLD" then
        playerCast = nil
        return
    end
    if IsSecret(guid) then guid = nil end
    local kind = playerCastStarts[event]
    if kind then
        playerCast = {kind = kind, guid = guid}
    elseif playerCast then
        if guid and playerCast.guid and guid ~= playerCast.guid then return end
        local stop = playerCastStops[event]
        local failed = playerCastFailures[event]
        if stop == true or stop == playerCast.kind or (failed and guid and playerCast.guid) then
            playerCast = false
        elseif failed then
            -- A failed attempt without a readable GUID may belong to a different cast.
            playerCast.uncertain = true
        end
    end
end

local function ReadCast(unit)
    local casting = UnitCastingInfo(unit)
    if not IsSecret(casting) and casting ~= nil then return true end
    local channel = UnitChannelInfo(unit)
    if not IsSecret(channel) and channel ~= nil then return true end
    if not IsSecret(casting) and not IsSecret(channel) then return false end
    if isModern and unit == "player" and playerCast ~= nil then
        if playerCast and playerCast.uncertain then return PAUSED end
        return playerCast ~= false
    end
    return PAUSED
end

local function GetCastObserver(unit)
    local observer = castObservers[unit]
    if observer then return observer end
    local frame = CreateFrame("Frame")
    observer = {frame = frame, conditions = {}}
    castObservers[unit] = observer
    frame:SetScript("OnEvent", function(_, event, _, guid)
        -- RegisterUnitEvent already scopes the event. Its payload may be secret.
        if unit == "player" then RecordPlayerCast(event, guid) end
        local ok, result = pcall(ReadCast, unit)
        -- If the API throws, fall back to the engine's guarded read, which
        -- handles protected errors and reports unexpected failures once.
        if not ok then result = nil end
        local list = observer.scratch or {}
        observer.scratch = nil
        local n = 0
        for condition in pairs(observer.conditions) do
            n = n + 1
            list[n] = condition
        end
        for i = 1, n do
            local condition = list[i]
            list[i] = nil
            if observer.conditions[condition] then condition:SetValue(result) end
        end
        observer.scratch = list
    end)
    return observer
end

local function SetCastSubscription(condition, unit)
    local previous = castSubscriptions[condition]
    if previous == nil or previous == unit then return end
    castSubscriptions[condition] = unit
    if previous then
        local observer = castObservers[previous]
        observer.conditions[condition] = nil
        if not next(observer.conditions) then
            observer.frame:UnregisterAllEvents()
            if previous == "player" then playerCast = nil end
        end
    end
    if not unit then return end
    local observer = GetCastObserver(unit)
    if not next(observer.conditions) then
        if unit == "player" then
            for event in pairs(playerCastStarts) do observer.frame:RegisterUnitEvent(event, unit) end
            for event in pairs(playerCastStops) do observer.frame:RegisterUnitEvent(event, unit) end
            for event in pairs(playerCastFailures) do observer.frame:RegisterUnitEvent(event, unit) end
            observer.frame:RegisterEvent("PLAYER_ENTERING_WORLD")
        else
            for _, event in ipairs(castEvents) do observer.frame:RegisterUnitEvent(event, unit) end
        end
    end
    observer.conditions[condition] = true
end

Conditions:RegisterParameter("Unit is Casting", {
    combatSensitive = true,
    version = 2,
    type = "Truth",
    category = CATEGORY,
    Events = not isModern and castEvents or nil,
    OnActivate = isModern and function(self)
        castSubscriptions[self] = false
    end or nil,
    OnDeactivate = isModern and function(self)
        SetCastSubscription(self, false)
        castSubscriptions[self] = nil
    end or nil,
    ParameterTypes = {
        "Unit",
    },

    Call = function(self)
        local unit = self.Parameters[1]:GetValue()
        if IsSecret(unit) then unit = nil end
        if isModern then
            local supported = unit == "player" or unit == "pet"
            SetCastSubscription(self, supported and unit or false)
            if not supported then return PAUSED end
        end
        if type(unit) ~= "string" then return PAUSED end
        return Conditions.ReadOnce("cast:" .. unit, ReadCast, unit)
    end,

    IsValid = function(self)
        if not isModern then return true end
        local unit = self.Parameters[1] and self.Parameters[1]:GetValue()
        if not IsSecret(unit) and (unit == "player" or unit == "pet") then
            return true
        end
        return false, "Only Player and Pet casts are supported on Retail/Forever"
    end,

    OnEvent = function(self, _, unit)
        if (unit == self.Parameters[1]:GetValue()) then
            self:SetValue()
        end
    end,
})

if isModern and type(UnitCastingInfo) == "function" and type(UnitChannelInfo) == "function" then
    local function ReadCastBarID(query, channel)
        -- Only castBarID is used: return 10 for casts and 11 for channels.
        local ok, _, _, _, _, _, _, _, _, _, id, channelID = pcall(query, "target")
        if channel then id = channelID end
        if not ok or IsSecret(id) then return PAUSED end
        if id == nil then return false end
        if type(id) ~= "number" or not (id >= 0 and id < math.huge) then return PAUSED end
        return true
    end

    local function ReadTargetBar()
        local casting = ReadCastBarID(UnitCastingInfo)
        if casting == true then return true end
        local channeling = ReadCastBarID(UnitChannelInfo, true)
        if channeling == true then return true end
        if casting == PAUSED or channeling == PAUSED then return PAUSED end
        return false
    end

    Conditions:RegisterParameter("Unit Has a Cast Bar", {
        type = "Truth",
        category = CATEGORY,
        eventOnly = true,
        recheckOnSecretEvent = true,
        Events = {
            "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED",
            "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
            "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED",
            "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
            "UNIT_SPELLCAST_EMPOWER_START", "UNIT_SPELLCAST_EMPOWER_STOP",
        },

        Call = function()
            return Conditions.ReadOnce(ReadTargetBar, ReadTargetBar)
        end,
        OnEvent = function(self, event, unit)
            if event == "PLAYER_ENTERING_WORLD" or unit == nil or unit == "target" then self:SetValue() end
        end,
    })
end

local pendingMount = setmetatable({}, {__mode = "k"})
Conditions:RegisterParameter("Unit is Mounted", {
    version = 2,
    type = "Truth",
    category = CATEGORY,
    recheckOnSecretEvent = true,
    Events = isModern and {
        "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_ENTERING_WORLD",
        "COMPANION_UPDATE", "SPELL_UPDATE_USABLE",
    } or {
        "PLAYER_ENTERING_WORLD", "COMPANION_UPDATE", "SPELL_UPDATE_USABLE",
    },
    OnDeactivate = function(self) pendingMount[self] = nil end,

    Call = function(self)
        return IsMounted()
    end,

    OnEvent = function(self, event, arg1)
        if event == "PLAYER_MOUNT_DISPLAY_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
            pendingMount[self] = nil
            self:SetValue()
        elseif event == "COMPANION_UPDATE" and arg1 == "MOUNT" then
            pendingMount[self] = true
            self:SetValue()
        elseif event == "SPELL_UPDATE_USABLE" and pendingMount[self] then
            -- Compatibility with the old companion-update sequence.
            pendingMount[self] = nil
            self:SetValue()
        end
    end,
})

-- A constant token can represent a new unit. Only rely on a child that
-- actually registered its identity event and refires even for equal tokens.
local identityEvents = {
    Target = {"target", "PLAYER_TARGET_CHANGED"},
    ["Mouseover Unit"] = {"mouseover", "UPDATE_MOUSEOVER_UNIT"},
    ["Focus Unit"] = {"focus", "PLAYER_FOCUS_CHANGED"},
}
local worldEvents = {"PLAYER_ENTERING_WORLD"}
local fixedReactionEvents = {"PLAYER_ENTERING_WORLD", "UNIT_FACTION"}

local function HasToken(node, token)
    return node and not node.paused and not node.inactive and not node.unavailable
        and not IsSecret(node.value) and node.value == token
end

local function TracksIdentity(node)
    local spec = node and identityEvents[node.name]
    local row = spec and Conditions.EventListeners[spec[2]]
    return row and row[node] and HasToken(node, spec[1])
end

-- Callers supply a checked public token. Keep raw API results so each
-- consumer retains its own nil, pause and protected-value handling.
function Conditions.ReadUnitExists(unit)
    return Conditions.ReadOnce("exists:" .. unit, UnitExists, unit)
end

local function ExistenceEvents(self)
    return TracksIdentity(self.Parameters[1]) and worldEvents or self.Events
end

local function EqualityEvents(self)
    local a, b = self.Parameters[1], self.Parameters[2]
    if a and a.name == "Player" then a, b = b, a end
    if b and b.name == "Player" and HasToken(b, "player") and TracksIdentity(a) then
        return worldEvents
    end
    return self.Events
end

Conditions:RegisterParameter("Unit Exists", {
    SelectEvents = ExistenceEvents,
    combatSensitive = true,
    version = 3,
    type = "Truth",
    category = CATEGORY,
    recheckOnSecretEvent = true,
    Events = unitReferenceEvents,
    ParameterTypes = {
        "Unit",
    },

    Init = function(self, create)
        self:SetParameter(1, create("Target"))
    end,

    Call = function(self)
        local unit = self.Parameters[1]:GetValue()
        if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
        local exists = Conditions.ReadUnitExists(unit)
        if IsSecret(exists) or type(exists) ~= "boolean" then return PAUSED end
        return exists
    end,
    OnEvent = RecheckUnitReferences,
})

Conditions:RegisterParameter("Unit is Unit", {
    SelectEvents = EqualityEvents,
    combatSensitive = true,
    version = 2,
    type = "Truth",
    category = CATEGORY,
    recheckOnSecretEvent = true,
    Events = unitReferenceEvents,
    ParameterTypes = {
        "Unit",
        "Unit",
    },

    Call = function(self)
        local a = self.Parameters[1]:GetValue()
        local b = self.Parameters[2]:GetValue()
        if IsSecret(a) or IsSecret(b) or type(a) ~= "string" or type(b) ~= "string" then
            return PAUSED
        end
        local same
        -- Only two changing operands may notify the same comparison twice.
        if self.Parameters[1].name == "Player" or self.Parameters[2].name == "Player" then
            same = UnitIsUnit(a, b)
        else
            same = Conditions.ReadOnce("same:" .. #a .. ":" .. a .. b, UnitIsUnit, a, b)
        end
        -- Preserve the original Classic nil behavior. On modern clients nil
        -- can mean a forbidden comparison and must not become false.
        if not isModern then return same end
        if IsSecret(same) or type(same) ~= "boolean" then return PAUSED end
        return same
    end,
    OnEvent = RecheckUnitReferences,
})

-- Registration order decides implicit defaults. Keep movement between the two
-- resource families and apply client restrictions only after all definitions.
local resources = {
    SafeRatio = SafeRatio,
    ReadPublicMaximum = ReadPublicMaximum,
    PlayerOnlyMaximum = PlayerOnlyMaximum,
    UnitReferenceChanged = UnitReferenceChanged,
    unitReferenceEvents = unitReferenceEvents,
}
addon.RegisterUnitHealth(resources)
addon.RegisterUnitHealth = nil

if isModern then
    local movement = setmetatable({}, {__mode = "k"})
    Conditions:RegisterParameter("Player Is Moving", {
        type = "Truth",
        category = CATEGORY,
        eventOnly = true,
        Events = {"PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "PLAYER_ENTERING_WORLD"},

        Call = function(self)
            local moving = movement[self]
            if moving ~= nil then return moving end
            local ok, speed = pcall(GetUnitSpeed, "player")
            if ok and not IsSecret(speed) and type(speed) == "number" and speed >= 0 and speed < math.huge then
                return speed > 0
            end
            return PAUSED
        end,
        OnEvent = function(self, event)
            if event == "PLAYER_ENTERING_WORLD" then
                movement[self] = nil
            else
                movement[self] = event == "PLAYER_STARTED_MOVING"
            end
            self:SetValue(movement[self])
        end,
        OnDeactivate = function(self) movement[self] = nil end,
    })
end

Conditions:RegisterParameter("Unit is Moving", {
    combatSensitive = true,
    version = 2,
    type = "Truth",
    category = CATEGORY,
    receivesUpdates = true,
    ParameterTypes = {
        "Unit",
    },

    Call = function(self)
        local speed = GetUnitSpeed(self.Parameters[1]:GetValue())
        if IsSecret(speed) then return PAUSED end
        return speed > 0
    end,
})

Conditions:RegisterParameter("Unit Speed", {
    combatSensitive = true,
    version = 2,
    type = "Number",
    category = CATEGORY,
    receivesUpdates = true,
    ParameterTypes = {
        "Unit",
    },

    Call = function(self)
        return GetUnitSpeed(self.Parameters[1]:GetValue())
    end,
})

Conditions:RegisterParameter("Unit Speed (Percent)", {
    combatSensitive = true,
    version = 2,
    type = "Number",
    category = CATEGORY,
    receivesUpdates = true,
    ParameterTypes = {
        "Unit",
    },

    Call = function(self)
        local speed = GetUnitSpeed(self.Parameters[1]:GetValue())
        if IsSecret(speed) then return PAUSED end
        return speed / 7
    end,
})

addon.RegisterUnitPower(resources)
addon.RegisterUnitPower = nil

-- A separate ordinary Boolean condition; this is faction disposition, not
-- UnitCanAttack/UnitCanAssist. Neutral creatures can still be attackable.
Conditions:RegisterParameter("Hostile Reaction", {
    version = 1, type = "Reaction", category = "Unit Reaction", value = "hostile",
})
Conditions:RegisterParameter("Neutral Reaction", {
    version = 1, type = "Reaction", category = "Unit Reaction", value = "neutral",
})
Conditions:RegisterParameter("Friendly Reaction", {
    version = 1, type = "Reaction", category = "Unit Reaction", value = "friendly",
})
Conditions:SetTypeDefault("Reaction", "Hostile Reaction")

local reactionEvents = {}
for _, event in ipairs(unitReferenceEvents) do reactionEvents[#reactionEvents + 1] = event end
reactionEvents[#reactionEvents + 1] = "UNIT_FACTION"

Conditions:RegisterParameter("Unit Reaction to Player", {
    OnActivate = StartReading, OnDeactivate = StopReading,
    version = 1,
    type = "Truth",
    category = CATEGORY,
    ParameterTypes = {"Unit", "Reaction"},
    recheckOnSecretEvent = true,
    Events = reactionEvents,
    SelectEvents = function(self)
        return TracksIdentity(self.Parameters[1]) and fixedReactionEvents or self.Events
    end,
    Init = function(self, create)
        self:SetParameter(1, create("Target"))
    end,
    Call = function(self)
        local unit = self:GetParameter(1):GetValue()
        local wanted = self:GetParameter(2):GetValue()
        if IsSecret(unit) or IsSecret(wanted) or type(unit) ~= "string" then
            return PAUSED
        end
        local reaction = ReadUnit(self, "reactionToPlayer:", UnitReaction, unit, "player")
        if IsSecret(reaction) or type(reaction) ~= "number"
            or reaction < 1 or reaction > 8 then return PAUSED end
        if wanted == "hostile" then return reaction < 4 end
        if wanted == "neutral" then return reaction == 4 end
        if wanted == "friendly" then return reaction > 4 end
        return PAUSED
    end,
    OnEvent = function(self, event, unit)
        if event == "UNIT_FACTION" then
            if unit == self:GetParameter(1):GetValue() then self:SetValue() end
        else
            RecheckUnitReferences(self, event, unit)
        end
    end,
})

-- A single public kind serves both branches of Dungeon OR Raid. An
-- unavailable sample must not become a positive result under negation.
local function InstanceKind()
    local inside, kind = IsInInstance()
    if IsSecret(inside) or IsSecret(kind) or inside == nil then return nil end
    if not inside then return false end
    return kind or true
end

Conditions:RegisterParameter("Unit in Instance", {
    version = 1,
    type = "Truth",
    category = CATEGORY,
    ParameterTypes = {
        "Instance",
    },
    Events = {"ZONE_CHANGED_NEW_AREA"},

    Call = function(self)
        local kind = Conditions.ReadOnce(InstanceKind, InstanceKind)
        if kind == nil then return PAUSED end
        local wanted = self:GetParameter(1):GetValue()
        return kind and (wanted == "any" or wanted == kind) or false
    end,
})

if isModern then
    Conditions:RegisterParameter("Boss", {
        version = 2,
        indexLimit = 4,
        type = "Unit",
        category = CATEGORY,
        ParameterTypes = {
            "Number",
        },

        Call = function(self)
            return "boss"..self.Parameters[1]:GetValue()
        end,

        Init = InitUnitIndex,
        IsValid = ValidUnitIndex,
    })

    Conditions:RegisterParameter("Vehicle", {
        version = 2,
        type = "Unit",
        category = CATEGORY,
        value = "vehicle",
        recheckOnSecretEvent = true,
        refireOnSecretEvent = true,
        Events = {"UNIT_ENTERED_VEHICLE", "UNIT_EXITED_VEHICLE"},
        OnEvent = function(self)
            self:FireValueChanged()
        end,
    })

    Conditions:RegisterParameter("Unit in Vehicle", {
        OnActivate = StartReading, OnDeactivate = StopReading,
        version = 2,
        type = "Truth",
        category = CATEGORY,
        Events = {"UNIT_ENTERED_VEHICLE", "UNIT_EXITED_VEHICLE"},
        ParameterTypes = {
            "Unit",
        },

        Call = function(self)
            local unit = self.Parameters[1]:GetValue()
            if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
            local inVehicle = ReadUnit(self, "vehicle:", UnitInVehicle, unit)
            if IsSecret(inVehicle) then return PAUSED end
            return not not inVehicle
        end,

        OnEvent = function(self, event, unit)
            if (unit == self.Parameters[1]:GetValue()) then
                self:SetValue(event == "UNIT_ENTERED_VEHICLE")
            end
        end,
    })
end

-- Mainline or Burning Crusade Classic
if (isModern or WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC) then
    Conditions:RegisterParameter("Focus Unit", {
        version = 2,
        type = "Unit",
        category = CATEGORY,
        value = "focus",
        recheckOnSecretEvent = true,
        refireOnSecretEvent = true,
        Events = {"PLAYER_FOCUS_CHANGED"},
        OnEvent = function(self)
            self:FireValueChanged()
        end,
    })

    Conditions:RegisterParameter("Arena Opponent", {
        version = 2,
        indexLimit = 5,
        type = "Unit",
        category = CATEGORY,
        ParameterTypes = {
            "Number",
        },

        Call = function(self)
            return "arena"..self.Parameters[1]:GetValue()
        end,

        Init = InitUnitIndex,
        IsValid = ValidUnitIndex,
    })
end

-- The Classic client disables the Midnight secret-value system entirely.
-- Combat-sensitive readings are therefore allowed to update in Classic;
-- the Kong fader still enforces Blizzard's protection of combat UI frames.
if not isModern then
    for _, definition in pairs(Conditions.Parameters) do
        if definition.category == CATEGORY then
            definition.combatSensitive = false
        end
    end
else
    -- On Retail and Forever direct numeric Health/Power queries are often
    -- secret. The two Low predicates are available through a separate visual
    -- gate (Player or Pet Health, Player Power, fixed 0-100 threshold).
    local restricted = {
        "Unit Health", "Unit Health (Percent)",
        "Unit Speed", "Unit Speed (Percent)", "Unit is Moving",
    }
    for _, name in ipairs(restricted) do
        local definition = Conditions.Parameters[name]
        if definition then
            definition.unavailable = true
            definition.isHidden = true
            definition.Events = nil
            definition.receivesUpdates = false
            definition.combatSensitive = false
            definition.disabledReason = "Unavailable on Retail/Forever; retained for Classic profiles"
            definition.IsValid = function(self)
                return false, self.disabledReason
            end
        end
    end
    -- Only a literal Player operand has an equivalent modern event source.
    -- Keep the original serialized tree for the next Classic session.
    local legacyMovement = Conditions.Parameters["Unit is Moving"]
    local playerMovement = Conditions.Parameters["Player Is Moving"]
    local playerAdapter = setmetatable({
        ParameterTypes = legacyMovement.ParameterTypes,
    }, {__index = playerMovement})
    legacyMovement.ResolveUnavailable = function(node)
        local operand = type(node.Parameters) == "table" and node.Parameters[1]
        if type(operand) == "table" and operand.name == "Player"
            and (operand.value == nil or operand.value == "player") then return playerAdapter end
    end
    -- Low nodes still pause in the normal Lua Boolean engine whenever the
    -- underlying value is secret. SecretAlpha reads their static arguments
    -- and evaluates the resource via Unit*Percent(curve), never via Lua.
    for _, name in ipairs({"Unit Health is Low", "Unit Power is Low"}) do
        local definition = Conditions.Parameters[name]
        if definition then
            definition.combatSensitive = false
            definition.isVisualSecretGate = true
            definition.IsValid = function(self)
                local args = self.Parameters or {}
                local isPower = name == "Unit Power is Low"
                local unitNode = args[isPower and 2 or 1]
                local percentNode = args[isPower and 3 or 2]
                local unit = unitNode and unitNode:GetValue()
                local percent = percentNode and percentNode:GetValue()
                if IsSecret(unit) or (unit ~= "player" and (isPower or unit ~= "pet")) then
                    return false, isPower and "Secret Power supports Player only" or "Secret Health supports Player or Pet only"
                end
                if IsSecret(percent) or type(percent) ~= "number" or percent < 0 or percent > 100 then
                    return false, "Threshold must be a number between 0 and 100"
                end
                if isPower then
                    local powerNode = args[1]
                    -- A shared profile can select an automatic resource that
                    -- does not exist on the character editing the rule.
                    if powerNode and powerNode.automaticPower then return true end
                    local power = powerNode and powerNode:GetValue()
                    if IsSecret(power) or type(power) ~= "number" or power < 0 then
                        return false, "Select a static Power type"
                    end
                end
                return true
            end
        end
    end
    -- The remaining unit queries can be used when their results are public.
    -- issecretvalue() continues to guard any unexpectedly protected results.
    for _, name in ipairs({
        "Unit Name", "Unit is Casting", "Unit Exists", "Unit is Unit",
        "Unit Health Maximum", "Unit Power Maximum",
        "Unit Power", "Unit Power (Percent)",
        "Unit is Dead", "Unit is Ghost", "Unit is Dead or Ghost",
        "Unit in Range of Spell",
    }) do
        local definition = Conditions.Parameters[name]
        if definition then definition.combatSensitive = false end
    end
end
