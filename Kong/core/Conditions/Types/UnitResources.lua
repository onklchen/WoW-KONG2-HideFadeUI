-- Unit Health
do
    -- Register health readings and the native low-health warning.
    -- Unit.lua supplies shared readers once, at the original registration point.
    local _, addon = ...
    local Conditions = addon.Conditions
    local CATEGORY = "Unit"
    local IsSecret = Conditions.IsSecretValue
    local PAUSED = Conditions.PAUSED
    local isModern = addon.Client.isMainline

    -- A single subscriber can skip key creation. Count the whole family so
    -- maximum, percent and threshold expressions still share common inputs.
    local readers = 0
    local function StartReading() readers = readers + 1 end
    local function StopReading(self)
        if not self.unavailable then readers = readers - 1 end
    end

    -- Only public scalar inputs are used as keys. Native Secret curves keep
    -- their own sinks and never enter the condition read cache.
    local function Health(unit)
        if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
        if readers == 1 then return UnitHealth(unit) end
        return Conditions.ReadOnce("health:" .. unit, UnitHealth, unit)
    end

    local function Maximum(unit)
        if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
        if readers == 1 then return UnitHealthMax(unit) end
        return Conditions.ReadOnce("healthMax:" .. unit, UnitHealthMax, unit)
    end

    function addon.RegisterUnitHealth(resources)
        local SafeRatio = resources.SafeRatio
        local ReadPublicMaximum = resources.ReadPublicMaximum
        local PlayerOnlyMaximum = resources.PlayerOnlyMaximum

        Conditions:RegisterParameter("Unit Health", {
            resourceUnit = 1,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 2,
            type = "Number",
            category = CATEGORY,
            Events = {"UNIT_HEALTH"},
            ParameterTypes = {
                "Unit",
            },

            Call = function(self)
                return Health(self.Parameters[1]:GetValue())
            end,

            OnEvent = function(self, _, unit)
                if (unit == self.Parameters[1]:GetValue()) then
                    self:SetValue()
                end
            end,
        })

        Conditions:RegisterParameter("Unit Health Maximum", {
            resourceUnit = 1,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 2,
            type = "Number",
            category = CATEGORY,
            recheckOnSecretEvent = true,
            Events = isModern and {"UNIT_MAXHEALTH", "PLAYER_ENTERING_WORLD"}
                or {"UNIT_MAXHEALTH"},
            ParameterTypes = {
                "Unit",
            },

            Call = function(self)
                if isModern and not PlayerOnlyMaximum(self, 1) then return PAUSED end
                local unit = self.Parameters[1]:GetValue()
                if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
                return ReadPublicMaximum(Maximum(unit))
            end,

            IsValid = function(self)
                if not isModern or PlayerOnlyMaximum(self, 1) then return true end
                return false, "Only Player maximum health is supported on Retail/Forever"
            end,

            OnEvent = function(self, event, unit)
                if event == "PLAYER_ENTERING_WORLD" or unit == self.Parameters[1]:GetValue() then
                    self:SetValue()
                end
            end,
        })

        Conditions:RegisterParameter("Unit Health (Percent)", {
            resourceUnit = 1,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 2,
            type = "Number",
            category = CATEGORY,
            Events = {"UNIT_HEALTH", "UNIT_MAXHEALTH"},
            ParameterTypes = {
                "Unit",
            },

            Call = function(self)
                local unit = self.Parameters[1]:GetValue()
                return SafeRatio(Health(unit), Maximum(unit))
            end,

            OnEvent = function(self, _, unit)
                if (unit == self.Parameters[1]:GetValue()) then
                    self:SetValue()
                end
            end,
        })

        Conditions:RegisterParameter("Unit Health is Low", {
            resourceUnit = 1,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 1,
            type = "Truth",
            category = CATEGORY,
            Events = {"UNIT_HEALTH", "UNIT_MAXHEALTH"},
            ParameterTypes = {
                "Unit",
                "Number",
            },

            Init = function(self, create)
                self:SetParameter(2, create("User-Entered Number", 100))
            end,

            Call = function(self)
                local unit = self:GetParameter(1):GetValue()
                -- Pet Health uses the native curve. Other non-player units are unsupported on Mainline.
                if isModern and (IsSecret(unit) or unit ~= "player") then return PAUSED end
                local percent = self:GetParameter(2):GetValue()
                local ratio = SafeRatio(Health(unit), Maximum(unit))
                if ratio == PAUSED then return PAUSED end
                return ratio < percent / 100
            end,

            OnEvent = function(self, _, unit)
                if (unit == self.Parameters[1]:GetValue()) then
                    self:SetValue()
                end
            end,
        })

        if isModern then
            local warningCVar = "doNotFlashLowHealthWarning"
            local listeners = {}
            local watcher = {}
            local hookedFrame
            local panelEvents = {"UI.TopLevelParentShown", "UI.TopLevelParentHidden"}

            local function Refresh()
                for condition in pairs(listeners) do condition:SetValue() end
            end

            local function OnVisibilityChanged()
                if not next(listeners) then return end
                -- Blizzard also updates the warning during these callbacks.
                if not Conditions:Schedule(watcher, 0, Refresh, true) then Refresh() end
            end

            local function HookWarningFrame()
                local frame = LowHealthFrame
                if addon.RegionAccess.CanRead(frame) and frame ~= hookedFrame and frame.HookScript then
                    frame:HookScript("OnShow", OnVisibilityChanged)
                    frame:HookScript("OnHide", OnVisibilityChanged)
                    hookedFrame = frame
                end
            end

            Conditions:RegisterParameter("Player Health below 35%", {
                type = "Truth",
                category = CATEGORY,
                Events = {"PLAYER_ENTERING_WORLD", "CVAR_UPDATE"},
                recheckOnSecretEvent = true,
                OnActivate = function(self)
                    if not next(listeners) and EventRegistry then
                        for _, event in ipairs(panelEvents) do
                            EventRegistry:RegisterCallback(event, OnVisibilityChanged, watcher)
                        end
                    end
                    listeners[self] = true
                    HookWarningFrame()
                end,
                OnDeactivate = function(self)
                    listeners[self] = nil
                    if next(listeners) then return end
                    Conditions:CancelScheduled(watcher)
                    if EventRegistry then
                        for _, event in ipairs(panelEvents) do
                            EventRegistry:UnregisterCallback(event, watcher)
                        end
                    end
                end,
                OnEvent = function(self, event, name)
                    if event == "PLAYER_ENTERING_WORLD" then
                        HookWarningFrame()
                        OnVisibilityChanged()
                    elseif name == warningCVar then
                        OnVisibilityChanged()
                    end
                end,
                Call = function()
                    if not addon.RegionAccess.CanRead(LowHealthFrame) or not LowHealthFrame.IsVisible
                        or type(GetUIPanel) ~= "function" or type(GetCVarBool) ~= "function" then
                        return PAUSED
                    end
                    local disabled = GetCVarBool(warningCVar)
                    if IsSecret(disabled) or type(disabled) ~= "boolean" then return PAUSED end
                    if disabled then return false end
                    local fullscreen = GetUIPanel("fullscreen")
                    if IsSecret(fullscreen) then return PAUSED end
                    if fullscreen then return false end
                    local visible = LowHealthFrame:IsVisible()
                    if IsSecret(visible) or type(visible) ~= "boolean" then return PAUSED end
                    return visible
                end,
            })
        end
    end
end

-- Unit Power
do
    -- Register power readings, power filters and both resource update events.
    -- Unit.lua supplies shared readers once, at the original registration point.
    local _, addon = ...
    local Conditions = addon.Conditions
    local CATEGORY = "Unit"
    local IsSecret = Conditions.IsSecretValue
    local PAUSED = Conditions.PAUSED
    local isModern = addon.Client.isMainline

    -- A single subscriber can skip key creation. Count the whole family so
    -- maximum, percent and threshold expressions still share common inputs.
    local readers = 0
    local function StartReading() readers = readers + 1 end
    local function StopReading(self)
        if not self.unavailable then readers = readers - 1 end
    end

    -- An automatic selector can notify its parent in the very event that
    -- also refreshes the parent. Ordinary power events never change the selector.
    -- The resource id is part of the key even when the unit is constant.
    -- Check before concatenation. Keep bound combo points on their own path.
    local function Power(self, unit, power)
        if IsSecret(unit) or type(unit) ~= "string" or IsSecret(power) or type(power) ~= "number" then return PAUSED end
        if readers == 1 and (not self.Parameters[1].automaticPower or Conditions.IsPowerUpdate()) then return UnitPower(unit, power) end
        return Conditions.ReadOnce("power:" .. power .. ":" .. unit, UnitPower, unit, power)
    end

    local function Maximum(self, unit, power)
        if IsSecret(unit) or type(unit) ~= "string" or IsSecret(power) or type(power) ~= "number" then return PAUSED end
        if readers == 1 and (not self.Parameters[1].automaticPower or Conditions.IsPowerUpdate()) then return UnitPowerMax(unit, power) end
        return Conditions.ReadOnce("powerMax:" .. power .. ":" .. unit, UnitPowerMax, unit, power)
    end

    function addon.RegisterUnitPower(resources)
        local SafeRatio = resources.SafeRatio
        local ReadPublicMaximum = resources.ReadPublicMaximum
        local PlayerOnlyMaximum = resources.PlayerOnlyMaximum
        local UnitReferenceChanged = resources.UnitReferenceChanged
        local unitReferenceEvents = resources.unitReferenceEvents

        -- On Retail/Forever only these secondary player resources are candidates
        -- for normal Lua numeric evaluation. An explicitly permitted power type is
        -- NOT a promise that its value is public: every read is checked at runtime.
        -- Do not include primary resources (Mana/Rage/Focus/Energy/etc.) here.
        local PUBLIC_SECONDARY_POWER = {
            [4] = true,  -- Combo Points
            [5] = true,  -- Runes (subject to the client's UnitPower representation)
            [7] = true,  -- Soul Shards
            [9] = true,  -- Holy Power
            [12] = true, -- Chi
            [16] = true, -- Arcane Charges
            [19] = true, -- Essence
        }

        local function IsPublicSecondaryPowerType(power)
            return isModern and not IsSecret(power) and type(power) == "number"
                and PUBLIC_SECONDARY_POWER[power] == true
        end
        -- Shared with SecretAlpha and the config; does not read/scan any power.
        Conditions.IsPublicSecondaryPowerType = IsPublicSecondaryPowerType

        local function IsPublicSecondaryContext(self)
            local power = self:GetParameter(1):GetValue()
            local unit = self:GetParameter(2):GetValue()
            if IsSecret(unit) or unit ~= "player" then
                return false, "Only Player secondary power is supported on Retail/Forever"
            end
            if not addon.Client.SupportsPower(power) or not IsPublicSecondaryPowerType(power) then
                return false, "Only readable secondary Power types are supported on Retail/Forever"
            end
            return true
        end

        -- All applicable rules in an event dispatch use the same public player/target sample.
        local function ReadBoundPoints()
            local ok, points = pcall(GetComboPoints, "player", "target")
            if not ok or IsSecret(points) then return nil end
            return points
        end

        local function ReadSecondaryPower(self, unit, power)
            if IsSecret(unit) or type(unit) ~= "string" or unit ~= "player"
                or not IsPublicSecondaryPowerType(power) then return PAUSED end
            -- Check availability before querying power, otherwise an unused resource
            -- with a public zero value would look like a real empty resource.
            local bound = addon.Client.isForever and power == 4 and type(GetComboPoints) == "function"
            local maximum = ReadPublicMaximum(Maximum(self, unit, power))
            if maximum == PAUSED then return PAUSED end
            if maximum == 0 then return Conditions.INACTIVE end
            local value
            if bound then
                value = ReadPublicMaximum(Conditions.ReadOnce(ReadBoundPoints, ReadBoundPoints))
            else
                value = ReadPublicMaximum(Power(self, unit, power))
            end
            if value == PAUSED then return PAUSED end
            return value, maximum
        end

        local POWER_NAMES = {
            [0] = "MANA",
            "RAGE",
            "FOCUS",
            "ENERGY",
            "COMBO_POINTS",
            "RUNES",
            "RUNIC_POWER",
            "SOUL_SHARDS",
            "ECLIPSE",
            "HOLY_POWER",
            "ALTERNATE",
        }
        if isModern then
            POWER_NAMES[8] = "LUNAR_POWER"
            POWER_NAMES[11] = "MAELSTROM"
            POWER_NAMES[13] = "INSANITY"
            POWER_NAMES[17] = "FURY"
            POWER_NAMES[12] = "CHI"
            POWER_NAMES[16] = "ARCANE_CHARGES"
            POWER_NAMES[18] = "PAIN"
            POWER_NAMES[19] = "ESSENCE"
        end

        -- A missing key means "unknown", so visual gates must refresh conservatively.
        local powerByToken = {}
        for power, token in pairs(POWER_NAMES) do powerByToken[token] = power end
        function Conditions.PowerFromToken(token)
            if not IsSecret(token) and type(token) == "string" then return powerByToken[token] end
        end

        do
            local anyPower = "Any Power"
            local filterType = "Power Update Filter"
            Conditions:RegisterParameter(anyPower, {
                type = filterType,
                category = CATEGORY,
            })

            local selections = setmetatable({}, {__mode = "k"})
            local function ReadPowerFilter(filter)
                if not filter or filter.name == anyPower then return nil end
                local power = filter:GetValue()
                if IsSecret(power) then return PAUSED end
                if not addon.Client.SupportsPower(power) or not POWER_NAMES[power] then
                    return Conditions.INACTIVE
                end
                return POWER_NAMES[power]
            end

            local function ReadTimestamp(self)
                local unit = self.Parameters[1]:GetValue()
                if IsSecret(unit) or type(unit) ~= "string" then return PAUSED end
                local power = ReadPowerFilter(self.Parameters[2])
                if power == PAUSED or power == Conditions.INACTIVE then return power end
                local previous = selections[self]
                if previous then
                    local changed = previous.unit and (previous.unit ~= unit or previous.power ~= power)
                    previous.unit, previous.power = unit, power
                    if changed then return -math.huge end
                end
                return self.value
            end

            local function OnUpdateEvent(self, event, eventUnit, eventPower)
                if IsSecret(eventUnit) then return end
                local unit = self.Parameters[1]:GetValue()
                if IsSecret(unit) or type(unit) ~= "string" then return end
                if event == self.updateEvent then
                    -- A foreign update cannot change this timestamp. Avoid resolving
                    -- resource filters for other group members on every update.
                    if eventUnit ~= unit then return end
                    local filter = self.Parameters[2]
                    local power = filter and ReadPowerFilter(filter)
                    if power == nil or (type(power) == "string" and not IsSecret(eventPower) and eventPower == power) then
                        self:SetValue(GetTime())
                    end
                elseif UnitReferenceChanged(unit, event, eventUnit) then
                    local power = ReadPowerFilter(self.Parameters[2])
                    if power == PAUSED or power == Conditions.INACTIVE then return end
                    -- A token such as "target" can now refer to a different unit.
                    self:SetValue(-math.huge)
                end
            end

            local definitions = {
                {name = "Unit Health Update", event = "UNIT_HEALTH",
                    parameters = {"Unit"}},
                {name = "Unit Power Update", event = "UNIT_POWER_UPDATE",
                    parameters = {"Unit", {filterType, "Power"}}},
            }
            for _, definition in ipairs(definitions) do
                local events = {definition.event}
                for _, event in ipairs(unitReferenceEvents) do events[#events + 1] = event end
                if isModern then events[#events + 1] = "PLAYER_SOFT_ENEMY_CHANGED" end
                Conditions:RegisterParameter(definition.name, {
                    type = "Event",
                    category = CATEGORY,
                    ParameterTypes = definition.parameters,
                    Events = events,
                    resourceUnit = 1,
                    updateEvent = definition.event,
                    handlesSecretEventArguments = true,
                    value = -math.huge,
                    OnActivate = function(self) selections[self] = selections[self] or {} end,
                    Call = ReadTimestamp,
                    OnEvent = OnUpdateEvent,
                })
            end
        end

        local powerEvents = isModern and {
            "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER",
            "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED",
            "UPDATE_SHAPESHIFT_FORM",
        } or {"UNIT_POWER_UPDATE", "UNIT_MAXPOWER"}

        -- Target-bound points can move without a change in the power count.
        local selectPowerEvents
        if addon.Client.isForever then
            local targeted = {"PLAYER_TARGET_CHANGED", "COMBO_TARGET_CHANGED"}
            for _, event in ipairs(powerEvents) do targeted[#targeted + 1] = event end
            selectPowerEvents = function(self)
                local operand = self.Parameters[1]
                if operand.name == "Combo Points" then return targeted end
                return powerEvents
            end
        end

        local function RecheckPowerEvent(self, event, unit, powerToken)
            if event == "PLAYER_TARGET_CHANGED" or event == "COMBO_TARGET_CHANGED" then
                local power = self.Parameters[1]:GetValue()
                if not IsSecret(power) and power == 4 then self:SetValue() end
                return
            end
            if event == "PLAYER_ENTERING_WORLD" or event == "UPDATE_SHAPESHIFT_FORM"
                or (event == "PLAYER_SPECIALIZATION_CHANGED" and unit == "player") then
                self:SetValue()
            elseif unit == self:GetParameter(2):GetValue() then
                if event == "UNIT_DISPLAYPOWER" or
                   (powerToken == POWER_NAMES[self:GetParameter(1):GetValue()]
                    and (event == "UNIT_POWER_UPDATE" or event == "UNIT_MAXPOWER")) then
                    self:SetValue()
                end
            end
        end

        Conditions:RegisterParameter("Unit Power", {
            resourceUnit = 2,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 3,
            type = "Number",
            category = CATEGORY,
            recheckOnSecretEvent = true,
            Events = powerEvents,
            SelectEvents = selectPowerEvents,
            ParameterTypes = {"Power", "Unit"},

            Call = function(self)
                local power = self:GetParameter(1):GetValue()
                local unit = self:GetParameter(2):GetValue()
                if not addon.Client.SupportsPower(power) then return Conditions.INACTIVE end
                if isModern then return ReadSecondaryPower(self, unit, power) end
                return Power(self, unit, power)
            end,

            IsValid = function(self)
                if not isModern then return true end
                return IsPublicSecondaryContext(self)
            end,
            OnEvent = RecheckPowerEvent,
        })

        Conditions:RegisterParameter("Unit Power Maximum", {
            resourceUnit = 2,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 3,
            type = "Number",
            category = CATEGORY,
            recheckOnSecretEvent = true,
            Events = isModern and {
                "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", "PLAYER_ENTERING_WORLD",
                "PLAYER_SPECIALIZATION_CHANGED", "UPDATE_SHAPESHIFT_FORM",
            } or {"UNIT_MAXPOWER"},
            ParameterTypes = {
                "Power",
                "Unit",
            },

            Call = function(self)
                if isModern and not PlayerOnlyMaximum(self, 2) then return PAUSED end
                local unit = self.Parameters[2]:GetValue()
                local power = self.Parameters[1]:GetValue()
                if IsSecret(unit) or type(unit) ~= "string"
                    or IsSecret(power) or type(power) ~= "number"
                    or power ~= power or power < 0 or power == math.huge then return PAUSED end
                if not addon.Client.SupportsPower(power) then return Conditions.INACTIVE end
                return ReadPublicMaximum(Maximum(self, unit, power))
            end,

            IsValid = function(self)
                if not isModern or PlayerOnlyMaximum(self, 2) then return true end
                return false, "Only Player maximum power is supported on Retail/Forever"
            end,

            OnEvent = function(self, event, unit, power)
                if event == "PLAYER_ENTERING_WORLD" or event == "UPDATE_SHAPESHIFT_FORM"
                    or (event == "PLAYER_SPECIALIZATION_CHANGED" and unit == "player")
                    or (event == "UNIT_DISPLAYPOWER" and unit == self.Parameters[2]:GetValue())
                    or (event == "UNIT_MAXPOWER" and unit == self.Parameters[2]:GetValue()
                        and power == POWER_NAMES[self.Parameters[1]:GetValue()]) then
                    self:SetValue()
                end
            end,
        })

        Conditions:RegisterParameter("Unit Power (Percent)", {
            resourceUnit = 2,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 3,
            type = "Number",
            category = CATEGORY,
            recheckOnSecretEvent = true,
            Events = powerEvents,
            SelectEvents = selectPowerEvents,
            ParameterTypes = {"Power", "Unit"},

            Call = function(self)
                local power = self:GetParameter(1):GetValue()
                local unit = self:GetParameter(2):GetValue()
                if not addon.Client.SupportsPower(power) then return Conditions.INACTIVE end
                if isModern then
                    local value, maximum = ReadSecondaryPower(self, unit, power)
                    if value == PAUSED or value == Conditions.INACTIVE then return value end
                    return value / maximum
                end
                return SafeRatio(Power(self, unit, power), Maximum(self, unit, power))
            end,

            IsValid = function(self)
                if not isModern then return true end
                return IsPublicSecondaryContext(self)
            end,
            OnEvent = RecheckPowerEvent,
        })

        Conditions:RegisterParameter("Unit Power is Low", {
            resourceUnit = 2,
            OnActivate = StartReading, OnDeactivate = StopReading,
            combatSensitive = true,
            version = 1,
            type = "Truth",
            category = CATEGORY,
            recheckOnSecretEvent = true,
            ParameterTypes = {"Power", "Unit", "Number"},
            Events = powerEvents,
            SelectEvents = selectPowerEvents,

            Init = function(self, create)
                self:SetParameter(3, create("User-Entered Number", 100))
            end,

            Call = function(self)
                local power = self:GetParameter(1):GetValue()
                local unit = self:GetParameter(2):GetValue()
                local percent = self:GetParameter(3):GetValue()
                if IsSecret(percent) or type(percent) ~= "number" or percent ~= percent
                    or percent < 0 or percent > 100 or percent == math.huge then return PAUSED end
                if IsSecret(power) or not addon.Client.SupportsPower(power) then return Conditions.INACTIVE end
                local ratio
                if isModern and IsPublicSecondaryPowerType(power) then
                    local value, maximum = ReadSecondaryPower(self, unit, power)
                    if value == PAUSED or value == Conditions.INACTIVE then return value end
                    ratio = value / maximum
                else
                    -- Preserve the established native Curve gate for primary/secret
                    -- resources. This direct Lua result may pause; the gate handles it.
                    if IsSecret(unit) or IsSecret(power) then return PAUSED end
                    local maximum = Maximum(self, unit, power)
                    if not IsSecret(maximum) and maximum == 0 then return Conditions.INACTIVE end
                    ratio = SafeRatio(Power(self, unit, power), maximum)
                    if ratio == PAUSED then return PAUSED end
                end
                return ratio < percent / 100
            end,
            OnEvent = RecheckPowerEvent,
        })
    end
end
