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

-- Native output needs only the public action and delay. Alpha also ranks
-- competing Show requests by endpoint and then by travel speed.
local function Stronger(trigger, best)
    if trigger.alphaIn ~= best.alphaIn then return trigger.alphaIn > best.alphaIn end
    return rate(trigger, "secondsIn") > rate(best, "secondsIn")
end

-- A disabled hover and a source card cannot set a deadline. An excluded
-- input still matters when deciding whether to release a native hide.
local function Kind(settings, trigger, native)
    if policy.IsConditionOnly(trigger) then return end
    if trigger == settings.Mouseover then
        if settings.mouseoverEnabled ~= false then return "hover" end
        return
    end
    if native and addon.NativeVisibility.Restricted(trigger.Condition) then return "excluded" end
    if trigger.visibilityAction == "hide" then return "hide" end
    return "show"
end

local function Hovering(settings)
    local hover = settings.Mouseover
    return hover and settings.mouseoverEnabled ~= false and (hover.refs or 0) > 0
        and not policy.IsConditionOnly(hover)
end

-- Return the action separately from its endpoints. No temporary table or
-- secret result enters this scan. The first active Hide wins unless hovered.
local function Decide(settings, native)
    local hovering = Hovering(settings)
    local best = hovering and settings.Mouseover or nil
    local last, hasHide, hasShow, excluded
    for _, trigger in ipairs(settings) do
        local kind = Kind(settings, trigger, native)
        local active = (trigger.refs or 0) > 0
        if kind == "excluded" then
            excluded = true
        elseif kind then
            if kind == "hide" then
                hasHide = true
                if active then
                    if hovering then return "show", settings.Mouseover, true end
                    return "hide", trigger, true
                end
            elseif kind == "show" then
                hasShow = true
                if active and (not best or (not native and Stronger(trigger, best))) then best = trigger end
            end
            if native and not active and trigger.lastFadeTime and (not last or trigger.lastFadeTime > last.lastFadeTime) then
                last = trigger
            end
        end
    end
    if best then return "show", best, hasHide end
    if hasHide and not hasShow then return "show", settings.TriggerDefaults, true end
    if excluded and not hasShow and settings.mouseoverEnabled == false then return "release" end
    return "rest", last or settings.TriggerDefaults
end

function policy.Native(settings)
    local action, trigger = Decide(settings, true)
    if action == "show" or action == "release" then return true end
    return false, trigger.secondsTillOut
end

local function Request(action, trigger, current)
    if action == "hide" then
        local speed = rate(trigger, "secondsOut")
        return trigger.alphaOut, travelTime(current, trigger.alphaOut, speed), trigger.secondsTillOut, speed
    end
    local speed = rate(trigger, "secondsIn")
    return trigger.alphaIn, travelTime(current, trigger.alphaIn, speed), 0, speed
end

--- No result when the active policy has no requested target.
---@param settings KongFrameSettings
---@param current number
---@return number|nil alpha
---@return number|nil seconds
---@return number|nil delay
---@return number|nil speed
function policy.OnActivated(settings, current)
    local action, trigger = Decide(settings)
    if action ~= "rest" then return Request(action, trigger, current) end
end

local function Rest(settings, current, alpha)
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

-- Lifecycle reconciliation prefers an active request. When none exists
-- the decision already established rest, so only outgoing timing remains.
function policy.Reconcile(settings, current)
    local target, seconds, delay, speed = policy.OnActivated(settings, current)
    if target ~= nil then return target, seconds, delay, speed end
    return Rest(settings, current)
end

---@param settings KongFrameSettings
---@param current number
---@return number alpha
---@return number seconds
---@return number delay
---@return number speed
function policy.OnDeactivated(settings, current)
    local action, winner, hasHide = Decide(settings)
    local alpha = action == "show" and winner.alphaIn or nil
    -- A weaker remaining Show may still need the outgoing rule's timing.
    if hasHide or (alpha ~= nil and alpha >= current) then return Request(action, winner, current) end
    return Rest(settings, current, alpha)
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
