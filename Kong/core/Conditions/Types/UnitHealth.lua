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
