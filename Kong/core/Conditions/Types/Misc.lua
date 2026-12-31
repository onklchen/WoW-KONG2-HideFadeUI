-- Register power and instance selectors, event timestamps and change predicates.
local _, addon = ...
local Conditions = addon.Conditions

local CATEGORY = nil

local isModern = addon.Client.isMainline


Conditions:RegisterParameter("Mana", {
    version = 2,
    type = "Power",
    category = CATEGORY,
    value = 0,
})
Conditions:SetTypeDefault("Power", "Mana")

Conditions:RegisterParameter("Rage", {
    version = 2,
    type = "Power",
    category = CATEGORY,
    value = 1,
})

Conditions:RegisterParameter("Energy", {
    version = 2,
    type = "Power",
    category = CATEGORY,
    value = 3,
})

Conditions:RegisterParameter("Combo Points", {
    version = 2,
    type = "Power",
    category = CATEGORY,
    value = 4,
})

Conditions:RegisterParameter("Dungeon", {
    version = 2,
    type = "Instance",
    category = CATEGORY,
    value = "party",
})
Conditions:SetTypeDefault("Instance", "Dungeon")

Conditions:RegisterParameter("Raid", {
    version = 2,
    type = "Instance",
    category = CATEGORY,
    value = "raid",
})

Conditions:RegisterParameter("Battleground", {
    version = 2,
    type = "Instance",
    category = CATEGORY,
    value = "pvp",
})

Conditions:RegisterParameter("Scenario", {
    version = 2,
    type = "Instance",
    category = CATEGORY,
    value = "scenario",
})

Conditions:RegisterParameter("Any", {
    version = 2,
    type = "Instance",
    category = CATEGORY,
    value = "any",
})

local eventStamps = setmetatable({}, {__mode = "k"})

local function SetElapsed(self, value)
    local setValue = Conditions.BaseParameter.SetValue
    if Conditions.IsSecretValue(value) or value ~= nil or not Conditions:IsActive(self) then return setValue(self, value) end
    local source = self.Parameters[1]
    local stamp = source:GetValue()
    if Conditions.IsSecretValue(stamp) or type(stamp) ~= "number" or source.paused or source.unavailable then
        eventStamps[self] = nil
        return setValue(self)
    end
    local elapsed = GetTime() - stamp
    -- After a deadline, the cached elapsed value may still be zero from the
    -- previous event. A new timestamp must notify the parent even at zero.
    local sameElapsed = stamp ~= eventStamps[self] and elapsed == self.value and not self.paused and not self.inactive
    eventStamps[self] = stamp
    local applied = setValue(self, elapsed)
    if applied and sameElapsed then self:FireValueChanged() end
    return applied
end

Conditions:RegisterParameter("Seconds Since Event", {
    type = "Number",
    category = CATEGORY,
    receivesUpdates = true,
    OnValueListenersChanged = function(self) Conditions:SetPolling(self, true) end,
    OnDeactivate = function(self) eventStamps[self] = nil end,
    SetValue = SetElapsed,
    ParameterTypes = {
        "Event",
    },

    Call = function(self)
        return GetTime() - self.Parameters[1]:GetValue()
    end,
})

function addon.EventWithin(node, stamp, duration)
    if Conditions.IsSecretValue(stamp) or Conditions.IsSecretValue(duration)
        or type(stamp) ~= "number" or type(duration) ~= "number"
        or stamp ~= stamp or duration ~= duration then return Conditions.PAUSED end
    local elapsed = GetTime() - stamp
    local recent = elapsed < duration
    if recent then
        local remaining = duration - elapsed
        if not Conditions:HasScheduledWithin(node, remaining) then
            Conditions:Schedule(node, remaining, function() node:SetValue() end)
        end
    else
        Conditions:CancelScheduled(node)
    end
    return recent
end

Conditions:RegisterParameter("Event Occurred Recently", {
    type = "Truth",
    category = CATEGORY,
    receivesUpdates = not addon.Client.capabilities.timers,
    ParameterTypes = {"Event", "Number"},

    Init = function(self, create)
        self:SetParameter(2, create("User-Entered Number", 5))
    end,

    Call = function(self)
        return addon.EventWithin(self, self.Parameters[1]:GetValue(), self.Parameters[2]:GetValue())
    end,
})

Conditions:RegisterParameter("Minimap Ping", {
    type = "Event",
    category = CATEGORY,
    Events = {"MINIMAP_PING"},
    value = -math.huge,

    OnEvent = function(self, _)
        return self:SetValue(GetTime())
    end,
})
Conditions:SetTypeDefault("Event", "Minimap Ping")

Conditions:RegisterParameter("Quest Acceptance", {
    type = "Event",
    isHidden = true,
    category = CATEGORY,
    Events = {"QUEST_ACCEPTED"},
    value = -math.huge,

    OnEvent = function(self, _)
        return self:SetValue(GetTime())
    end,
})

Conditions:RegisterParameter("Quest Update", {
    type = "Event",
    category = CATEGORY,
    Events = {"QUEST_WATCH_UPDATE"},
    value = -math.huge,

    OnEvent = function(self, _)
        return self:SetValue(GetTime())
    end,
})

local observedValues = setmetatable({}, {__mode = "k"})

Conditions:RegisterParameter("Change in Value", {
    type = "Event",
    category = CATEGORY,
    ParameterTypes = {
        "Any",
    },
    value = -math.huge,

    OnActivate = function(self) observedValues[self] = {} end,
    OnDeactivate = function(self) observedValues[self] = nil end,

    Call = function(self)
        local previous = observedValues[self]
        if not previous then return self.value end
        local child = self.Parameters[1]
        local value = child:GetValue()
        if Conditions.IsSecretValue(value) then return Conditions.PAUSED end
        if value == Conditions.INACTIVE then return Conditions.INACTIVE end
        local oldValue = previous.value
        local sameValue = oldValue == value or (oldValue ~= oldValue and value ~= value)
        local changed = previous.child == child and not sameValue
        -- A new child or a resumed subscription establishes a baseline.
        previous.child, previous.value = child, value
        if changed then return GetTime() end
        return self.value
    end,
})

-- Keep saved resource identities registered on every client.
do
    Conditions:RegisterParameter("Focus", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 2,
    })

    Conditions:RegisterParameter("Runes", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 5,
    })

    Conditions:RegisterParameter("Runic Power", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 6,
    })

    Conditions:RegisterParameter("Soul Shards", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 7,
    })

    Conditions:RegisterParameter("Eclipse", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 8,
    })

    Conditions:RegisterParameter("Holy Power", {
        version = 2,
        type = "Power",
        category = CATEGORY,
        value = 9,
    })

    Conditions:RegisterParameter("Alternate Power", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 10,
    })

    Conditions:RegisterParameter("Maelstrom", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 11,
    })

    Conditions:RegisterParameter("Chi", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 12,
    })

    Conditions:RegisterParameter("Insanity", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 13,
    })

    Conditions:RegisterParameter("Arcane Charges", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 16,
    })

    Conditions:RegisterParameter("Fury", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 17,
    })

    Conditions:RegisterParameter("Pain", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 18,
    })

    Conditions:RegisterParameter("Essence", {
        version = 1,
        type = "Power",
        category = CATEGORY,
        value = 19,
    })

end

-- SharedPolling installs the macro reader. RefreshAll handles combat end.
local hasFocus = isModern or WOW_PROJECT_ID == WOW_PROJECT_BURNING_CRUSADE_CLASSIC
if hasFocus or WOW_PROJECT_ID == WOW_PROJECT_CLASSIC then
    local macroEvents = {
        "PLAYER_REGEN_DISABLED", "UNIT_OTHER_PARTY_CHANGED", "UNIT_PET",
        "PLAYER_TARGET_CHANGED", "MODIFIER_STATE_CHANGED", "ACTIONBAR_PAGE_CHANGED",
        "UPDATE_BONUS_ACTIONBAR", "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM",
        "UPDATE_STEALTH", "RAID_ROSTER_UPDATE",
    }
    if hasFocus then macroEvents[#macroEvents + 1] = "PLAYER_FOCUS_CHANGED" end
    Conditions:RegisterParameter("Macro", {
        version = 3,
        type = "Truth",
        category = CATEGORY,
        ParameterTypes = {
            "Text",
        },
        Events = macroEvents,
        receivesUpdates = true,

        Init = function(self, create)
            self:SetParameter(1, create("User-Entered Text", "[flying]"))
        end,

        IsValid = function(self)
            local condition = string.match(self.Parameters[1]:GetValue(), "(%[.*%])");
            if not condition then
                return false, "Condition(s) must use square brackets (e.g. [flying])"
            end
            return true
        end,
    })
end

if hasFocus then
    Conditions:RegisterParameter("Arena", {
        version = 2,
        type = "Instance",
        category = CATEGORY,
        value = "arena",
    })
end

Conditions.IsPowerSupported = addon.Client.SupportsPower
-- Each Auto operand invalidates primary independently on a form or spec
-- change. Share only the raw player inputs inside this dispatch.
local function PlayerClassToken()
    local _, token = UnitClass("player")
    return token
end

local primary
function Conditions.InvalidatePrimaryPower() primary = nil end
function Conditions.ResolvePrimaryPower()
    if primary ~= nil then return primary ~= false and primary or nil end
    local class
    if type(UnitClass) == "function" then
        local ok, token = pcall(Conditions.ReadOnce, PlayerClassToken, PlayerClassToken)
        if ok and not Conditions.IsSecretValue(token) then class = token end
    end
    local value
    if class == "DRUID" then value = 0
    elseif type(UnitPowerType) == "function" then
        local ok, power = pcall(Conditions.ReadOnce, "primary:player", UnitPowerType, "player")
        if ok and not Conditions.IsSecretValue(power) and addon.Client.SupportsPower(power) then value = power end
    end
    if value == nil then
        local defaults = {WARRIOR = 1, PALADIN = 0, HUNTER = addon.Client.isRetail and 2 or 0,
            ROGUE = 3, PRIEST = 0, SHAMAN = 0, MAGE = 0, WARLOCK = 0, DRUID = 0,
            DEATHKNIGHT = 6, MONK = 3, DEMONHUNTER = 17, EVOKER = 0}
        value = defaults[class]
    end
    primary = addon.Client.SupportsPower(value) and value or false
    return primary ~= false and primary or nil
end
function Conditions.IsPowerAvailable(power, unit)
    if not addon.Client.SupportsPower(power) or type(UnitPowerMax) ~= "function" then return false end
    local ok, maximum = pcall(UnitPowerMax, unit or "player", power)
    return ok and not Conditions.IsSecretValue(maximum) and type(maximum) == "number"
        and maximum > 0 and maximum < math.huge
end
function Conditions.ResolveAutomaticPower(name)
    local power = Conditions.ResolvePrimaryPower()
    if name == "Auto (Mana/Energy)" and power ~= 0 and power ~= 3 then return nil end
    return power
end
for _, name in ipairs({"Auto (Class)", "Auto (Mana/Energy)"}) do
    Conditions:RegisterParameter(name, {
        type = "Power", automaticPower = true,
        Events = {"PLAYER_ENTERING_WORLD", "UNIT_DISPLAYPOWER", "PLAYER_SPECIALIZATION_CHANGED"},
        OnActivate = Conditions.InvalidatePrimaryPower,
        Call = function() return Conditions.ResolveAutomaticPower(name) or Conditions.INACTIVE end,
        OnEvent = function(self, event, unit)
            if event == "PLAYER_ENTERING_WORLD" or unit == "player" then
                Conditions.InvalidatePrimaryPower(); self:SetValue()
            end
        end,
    })
end
