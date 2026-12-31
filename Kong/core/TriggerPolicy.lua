-- Computes requested alpha and time from the public, persisted trigger fields.
-- Does not read or write UI regions, animations, or profile tables.
local _, addon = ...
local policy = {}
addon.TriggerPolicy = policy

-- A source card contributes to another rule, never to its own alpha.
-- Read the persisted flag directly so a draft cannot leave a stale second flag.
---@param trigger KongTriggerRecord|KongTrigger
---@return boolean linkedSource
function policy.IsConditionOnly(trigger)
    local tree = trigger.KongConfigTree
    return tree ~= nil and tree.conditionOnly == true
end

function policy.HasActiveAlphaRule(settings)
    for _, trigger in ipairs(settings) do
        if (trigger.refs or 0) > 0 and not policy.IsConditionOnly(trigger) then
            return true
        end
    end
    return false
end

local function rate(trigger, timeField)
    local low, high = trigger.alphaOut, trigger.alphaIn
    local seconds = trigger[timeField]
    if type(low) ~= "number" or type(high) ~= "number" then return 0 end
    if type(seconds) ~= "number" or seconds <= 0 then return math.huge end
    return math.abs(high - low) / seconds
end

local function travelTime(current, target, speed)
    if speed == math.huge or speed <= 0 or current == target then return 0 end
    return math.abs(target - current) / speed
end

local function FindHide(settings)
    local hidden, hasHide, hasShow
    for _, trigger in ipairs(settings) do
        if trigger.visibilityAction == "hide" and not policy.IsConditionOnly(trigger) then
            hasHide = true
            if (trigger.refs or 0) > 0 and not hidden then hidden = trigger end
        elseif trigger ~= settings.Mouseover
            and not policy.IsConditionOnly(trigger) then
            hasShow = true
        end
    end
    return hidden, hasHide, hasShow
end

local function HideRequest(settings, current, hidden)
    local hover = settings.Mouseover
    if hover and (hover.refs or 0) > 0 and not policy.IsConditionOnly(hover) then
        local speed = rate(hover, "secondsIn")
        return hover.alphaIn, travelTime(current, hover.alphaIn, speed), 0, speed
    end
    local alpha = hidden.alphaOut
    local speed = rate(hidden, "secondsOut")
    return alpha, travelTime(current, alpha, speed), hidden.secondsTillOut, speed
end

local function ShowTarget(settings)
    local alpha, velocity
    for _, trigger in ipairs(settings) do
        if trigger.visibilityAction ~= "hide" and trigger.refs and trigger.refs > 0
            and not policy.IsConditionOnly(trigger) then
            local speed = rate(trigger, "secondsIn")
            if alpha == nil or trigger.alphaIn > alpha
                or (trigger.alphaIn == alpha and speed > velocity) then
                alpha, velocity = trigger.alphaIn, speed
            end
        end
    end
    return alpha, velocity
end

local function RestoredVisibility(settings, current)
    local defaults = settings.TriggerDefaults
    local speed = rate(defaults, "secondsIn")
    return defaults.alphaIn, travelTime(current, defaults.alphaIn, speed), 0, speed
end

--- No result when the active policy has no requested target.
---@param settings KongFrameSettings
---@param current number
---@return number|nil alpha
---@return number|nil seconds
---@return number|nil delay
---@return number|nil speed
function policy.OnActivated(settings, current)
    local hidden, hasHide, hasShow = FindHide(settings)
    if hidden then return HideRequest(settings, current, hidden) end
    local alpha, velocity = ShowTarget(settings)
    if alpha ~= nil then return alpha, travelTime(current, alpha, velocity), 0, velocity end
    if hasHide and not hasShow then return RestoredVisibility(settings, current) end
end

---@param settings KongFrameSettings
---@param current number
---@return number alpha
---@return number seconds
---@return number delay
---@return number speed
function policy.OnDeactivated(settings, current)
    local hidden, hasHide, hasShow = FindHide(settings)
    if hidden then return HideRequest(settings, current, hidden) end
    local alpha, velocity = ShowTarget(settings)
    if alpha ~= nil and (hasHide or alpha >= current) then
        -- A remaining Show rule can still need to fade in, or stop a stronger
        -- rule's fade at the current alpha.
        return alpha, travelTime(current, alpha, velocity), 0, velocity
    end
    if hasHide and not hasShow then return RestoredVisibility(settings, current) end
    -- Live defaults inherit alphaOut through the profile and factory metatables.
    local restingAlpha = settings.TriggerDefaults.alphaOut
    if alpha ~= nil then restingAlpha = math.max(restingAlpha, alpha) end
    local recent, latest, slowest
    for _, trigger in ipairs(settings) do
        if (trigger.refs or 0) <= 0 and trigger.lastFadeTime ~= nil and not policy.IsConditionOnly(trigger) then
            local fadeRate = rate(trigger, "secondsOut")
            if not recent or trigger.lastFadeTime > latest
                or (trigger.lastFadeTime == latest and fadeRate < slowest) then
                recent, latest, slowest = trigger, trigger.lastFadeTime, fadeRate
            end
        end
    end
    if recent then
        return restingAlpha, travelTime(current, restingAlpha, slowest), recent.secondsTillOut, slowest
    end
    return restingAlpha, 0, settings.TriggerDefaults.secondsTillOut, math.huge
end

---@param trigger KongTrigger
---@param current number|nil
---@param now number
---@return number referenceTime
function policy.EndedAt(trigger, current, now)
    local speed = rate(trigger, "secondsOut")
    if speed <= 0 or speed == math.huge or type(current) ~= "number" then
        return now
    end
    return now + math.abs(trigger.alphaIn - current) / speed
end
