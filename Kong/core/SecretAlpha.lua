-- Visual-only Secret Value gate for Retail/Forever.
-- The first applicable Secret input per region drives the visual gate.
-- An unavailable resource suspends its whole rule. Later eligible Secret
-- leaves in older profiles are omitted according to the one-source policy.
-- No secret boolean or alpha is inspected by Lua. No saved fields are added.
local _, addon = ...
local Gate = {}
addon.SecretAlpha = Gate

local Conditions = addon.Conditions
local IsSecret = Conditions.IsSecretValue

-- Stored Condition nodes are plain tables until Inflate has attached the
-- runtime metatable. Startup profile checks must work with both forms.
local function ReadStatic(node)
    if not node or node.unavailable then return nil end
    if node.name == "Auto (Class)" or node.name == "Auto (Mana/Energy)" then return addon.Conditions.ResolveAutomaticPower(node.name) end
    if node.paused then return nil end
    local value
    if type(node.GetValue) == "function" then
        value = node:GetValue()
    else
        value = node.value
        if value == nil and addon.Conditions and addon.Conditions.Parameters then
            local definition = addon.Conditions.Parameters[node.name]
            if definition and not definition.unavailable then value = definition.value end
        end
    end
    if IsSecret(value) then return nil end
    return value
end

-- UnitPowerMax is readable for player on supported clients in the tested
-- scenarios. Zero means this resource is not available to the character.
-- Unknown/secret/error results are not interpreted as a usable resource.
local function HasPlayerPower(power)
    return addon.Conditions.IsPowerAvailable(power, "player")
end

-- Both renderers report unavailable power in saved rules and editor drafts.
-- On clients with visual gates, candidate selection handles the gated leaves.
local function PreviewPower(node, reasons, depth, include)
    if not node or depth > 30 then return end
    if node.name == "Unit Power is Low" and (not include or include(node)) then
        local args = node.Parameters or {}
        local power, unit = ReadStatic(args[1]), ReadStatic(args[2])
        if type(power) == "number" and not addon.Client.SupportsPower(power) then
            reasons[node] = "unsupported_power"
        elseif unit == "player" and not HasPlayerPower(power) then
            reasons[node] = "unavailable_power"
        end
    end
    local definition = Conditions.Parameters[node.name]
    if definition and definition.ParameterTypes then
        for index in ipairs(definition.ParameterTypes) do
            PreviewPower(node.Parameters and node.Parameters[index], reasons, depth + 1, include)
        end
    end
end

-- Era uses ordinary conditions and fades. Keep the core and editor interface
-- without allocating gate state, creating a frame or attaching listeners.
if addon.Client.isClassicEra then
    local function Noop() end
    local function Inactive() return false end

    Gate.Configure = Noop
    Gate.RecordPlain = Noop
    Gate.Redraw = Noop
    Gate.Suspend = Noop
    Gate.Unbind = Noop
    Gate.UnbindKeepingAlpha = Noop
    Gate.OnRangeSample = Noop
    Gate.IsActive = Inactive
    Gate.IsGateTrigger = Inactive
    Gate.Refresh = Inactive
    Gate.Resume = Inactive
    Gate.SetConstant = Inactive
    Gate.Sync = Inactive

    function Gate.KnownAlpha() return nil end
    function Gate.NeedsPlainRecovery() return nil end
    function Gate.CountMultipleInProfile() return 0 end

    function Gate.Preview(settings)
        local reasons = {}
        for _, trigger in ipairs(settings or {}) do
            PreviewPower(trigger.Condition, reasons, 0)
        end
        return {reasons = reasons}
    end
    return
end

local capabilities = addon.Client.capabilities
local curveSupported = capabilities.healthCurve or capabilities.powerCurve
local supported = curveSupported or (addon.Client.isMainline and capabilities.secretValues)

local states = setmetatable({}, {__mode = "k"})
local curveStates = setmetatable({}, {__mode = "k"})
local curveCounts = {player = 0, pet = 0, power = 0}
-- Keep watching availability even while a configured source is dormant.
local powerRegions = setmetatable({}, {__mode = "k"})
local petRegions = setmetatable({}, {__mode = "k"})
local rangeNodes = setmetatable({}, {__mode = "k"})
local rangeOwners = setmetatable({}, {__mode = "k"})
local OMITTED = {}
-- GetAlpha() can remain secret after SetAlpha(1). This cache ONLY represents
-- alphas Kong wrote after exiting visual-gate mode, not the secret result.
local lastPlainAlpha = setmetatable({}, {__mode = "k"})
local touchedBySecret = setmetatable({}, {__mode = "k"})
local recovered = setmetatable({}, {__mode = "k"})
-- A protected frame can become power-ineligible during combat. Retry the
-- transition back to the ordinary alpha path after combat ends.
local pendingPlainRecovery = setmetatable({}, {__mode = "k"})
local frame = CreateFrame("Frame")
local clock = GetTime
local Policy = addon.TriggerPolicy
local safeRegion, writePlain, resumePlain
local RemoveLeaves
local activeTransitions = {}
local updateEnabled = false
local eventNeeds = {}
local petHealthFrame
local RefreshResource

local playerHealthReady = false
local globalPlayerEvents, globalPetEvents = {}, {}
local unavailableEvents = {}
local PollMissingEvents

local function SetEvents(key, enabled, events, receiver, unit)
    if enabled == (eventNeeds[key] == true) then return end
    eventNeeds[key] = enabled or nil
    local global = unit == "pet" and globalPetEvents or globalPlayerEvents
    local ready = enabled
    unavailableEvents[key] = nil
    for _, event in ipairs(events) do
        if not enabled then
            pcall(receiver.UnregisterEvent, receiver, event)
            global[event] = nil
        elseif unit then
            local ok, registered = pcall(receiver.RegisterUnitEvent, receiver, event, unit)
            if not ok or registered == false then
                ready = false
                global[event] = true
                ok, registered = pcall(receiver.RegisterEvent, receiver, event)
                if not ok or registered == false then unavailableEvents[key] = true end
            end
        else
            pcall(receiver.RegisterEvent, receiver, event)
        end
    end
    if key == "playerHealth" then playerHealthReady = ready end
    if next(unavailableEvents) then
        Conditions:Schedule(unavailableEvents, 1, PollMissingEvents, true)
    else
        Conditions:CancelScheduled(unavailableEvents)
    end
end

-- A native unit filter is authoritative even when arguments are secret.
-- For global fallback registrations ignore only readable foreign units.
local function MatchesUnit(global, event, unit, expected)
    return not global[event] or Conditions.IsSecretValue(unit) or unit == nil or unit == expected
end

local healthEvents = {"UNIT_HEALTH", "UNIT_MAXHEALTH"}
local powerUpdates = {"UNIT_POWER_UPDATE"}
local powerChanges = {"UNIT_MAXPOWER", "UNIT_DISPLAYPOWER"}
local petChanges = {"UNIT_PET"}
local worldEvents = {"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED"}
local formEvents = {"PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "UPDATE_SHAPESHIFT_FORM"}

local function RefreshEvents()
    if not curveSupported then return end
    local playerHealth = curveCounts.player > 0
    local petHealth = curveCounts.pet > 0
    local hasPowerRules = next(powerRegions) ~= nil
    local hasPetRules = next(petRegions) ~= nil
    if petHealth and not petHealthFrame then
        petHealthFrame = CreateFrame("Frame")
        petHealthFrame:SetScript("OnEvent", function(_, event, unit)
            if MatchesUnit(globalPetEvents, event, unit, "pet") then RefreshResource("health", "pet") end
        end)
    end
    SetEvents("playerHealth", playerHealth, healthEvents, frame, "player")
    if petHealthFrame then SetEvents("petHealth", petHealth, healthEvents, petHealthFrame, "pet") end
    SetEvents("power", curveCounts.power > 0, powerUpdates, frame, "player")
    SetEvents("powerChanges", hasPowerRules, powerChanges, frame, "player")
    SetEvents("petChanges", hasPetRules, petChanges, frame, "player")
    SetEvents("world", playerHealth or hasPowerRules or hasPetRules, worldEvents, frame)
    SetEvents("form", playerHealth or hasPowerRules, formEvents, frame)
end

local function Clamp(value)
    return math.max(0, math.min(1, value))
end

local function RefreshDriver()
    local needed = next(activeTransitions) ~= nil
    if needed == updateEnabled then return end
    updateEnabled = needed
    frame:SetScript("OnUpdate", needed and Gate.OnUpdate or nil)
end

local function ForgetAnimation(region)
    activeTransitions[region] = nil
    RefreshDriver()
end

local function HasPet()
    local ok, exists = pcall(UnitExists, "pet")
    return ok and not IsSecret(exists) and exists == true
end

local function DescribeLeaf(node)
    local name = node.name
    if name ~= "Unit Health is Low" and name ~= "Unit Power is Low" then return nil end
    local args = node.Parameters or {}
    local isPower = name == "Unit Power is Low"
    local unit = ReadStatic(args[isPower and 2 or 1])
    local percentNode = args[isPower and 3 or 2]
    local percent = ReadStatic(percentNode)
    if not percentNode or percentNode.name ~= "User-Entered Number" then return nil end
    if (unit ~= "player" and (isPower or unit ~= "pet")) or type(percent) ~= "number" or percent ~= percent
       or percent < 0 or percent > 100 then return nil end
    local power, fixedPower
    if isPower then
        local powerNode = args[1]
        local definition = powerNode and addon.Conditions.Parameters[powerNode.name]
        if not definition or definition.type ~= "Power" then return nil end
        power = ReadStatic(powerNode)
        if not definition.automaticPower then fixedPower = power end
        -- An automatic selector remains valid without a resource on this character.
        if not definition.automaticPower and (type(power) ~= "number" or not (power >= 0 and power < math.huge)) then
            return nil
        end
    end
    return {node = node, kind = isPower and "power" or "health", unit = unit,
            threshold = percent / 100, power = power, fixedPower = fixedPower}
end

local function UnavailableResource(source)
    if source.kind == "power" then
        if source.power ~= nil and not addon.Client.SupportsPower(source.power) then return "unsupported_power" end
        if not HasPlayerPower(source.power) then return "unavailable_power" end
    elseif source.unit == "pet" and not HasPet() then
        return "unavailable_pet"
    end
end

-- A readable secondary Player Power Low leaf is an ordinary Boolean, not
-- an eligible Secret Curve candidate. This also applies to serialized trees
-- before the condition engine has inflated their parameter instances.
local function IsOrdinarySecondaryLow(node)
    if not node or node.name ~= "Unit Power is Low" then return false end
    local args = node.Parameters or {}
    local powerNode = args[1]
    local definition = powerNode and addon.Conditions.Parameters[powerNode.name]
    if definition and definition.automaticPower then return false end
    local power = ReadStatic(powerNode)
    local unit = ReadStatic(args[2])
    return unit == "player" and addon.Conditions
        and addon.Conditions.IsPublicSecondaryPowerType
        and addon.Conditions.IsPublicSecondaryPowerType(power) or false
end

local function Collect(node, found, depth, watched, trigger)
    if not node or depth > 30 then return false end
    if watched and Conditions.IsVisualSpellRange(node) then
        watched[node] = true
        local mode = Conditions.SpellRangeMode(node)
        if mode then
            found[#found + 1] = {trigger = trigger, node = node, source = {node = node, kind = "range", mode = mode}}
        end
        return true
    end
    if node.name == "Unit Power is Low" and IsOrdinarySecondaryLow(node) then
        return true -- remains available to normal Boolean evaluation
    end
    if (node.name == "Unit Health is Low" and capabilities.healthCurve)
        or (node.name == "Unit Power is Low" and capabilities.powerCurve) then
        found[#found + 1] = {trigger = trigger, node = node, source = DescribeLeaf(node)}
        return true
    end
    local definition = addon.Conditions.Parameters[node.name]
    for index in ipairs(definition and definition.ParameterTypes or {}) do
        Collect(node.Parameters and node.Parameters[index], found, depth + 1, watched, trigger)
    end
    return true
end

-- The first Secret Low leaf is resolved by a native Curve. Further leaves
-- are logically removed, NOT evaluated as false: And(A, omitted) -> A,
-- Or(A, omitted) -> A, Not(omitted) -> omitted. A fully omitted trigger
-- becomes inactive. This preserves surrounding ordinary Conditions.
local function HasIgnored(node, ignored, depth)
    if not node or depth > 30 then return false end
    if ignored[node] then return true end
    for _, child in ipairs(node.Parameters or {}) do
        if HasIgnored(child, ignored, depth + 1) then return true end
    end
    return false
end

local function ValidExpression(node, secretNode, ignored, depth)
    if not node or depth > 30 then return false end
    if node == secretNode then return true, true end
    if ignored[node] then return true end
    local name, args = node.name, node.Parameters or {}
    if name == "Condition" or name == "Not" then
        if #args ~= 1 then return false end
        return ValidExpression(args[1], secretNode, ignored, depth + 1)
    elseif name == "And" or name == "Or" then
        if #args ~= 2 then return false end
        local left, foundLeft = ValidExpression(args[1], secretNode, ignored, depth + 1)
        local right, foundRight = ValidExpression(args[2], secretNode, ignored, depth + 1)
        return left and right, foundLeft or foundRight
    end
    -- An unrecognized expression containing another Low predicate cannot
    -- safely be partially evaluated; the complete subtree is omitted.
    if HasIgnored(node, ignored, 0) then return true end
    local nested = {}
    Collect(node, nested, 0)
    local definition = addon.Conditions.Parameters[node.name]
    return #nested == 0 and (node.type or (definition and definition.type)) == "Truth"
end

-- Three-valued Boolean logic plus OMITTED (a removed/disabled subtree).
-- nil means paused/unknown and must never silently become false.
local function Evaluate(node, secretNode, secretTrue, ignored, depth, hovered)
    if not node or depth > 30 then return nil end
    if ignored[node] then return OMITTED end
    if node == secretNode then return secretTrue end
    local name, args = node.name, node.Parameters or {}
    if name == "Frame has Mouse Focus" then return hovered end
    if name == "Condition" then
        return Evaluate(args[1], secretNode, secretTrue, ignored, depth + 1, hovered)
    elseif name == "Not" then
        local v = Evaluate(args[1], secretNode, secretTrue, ignored, depth + 1, hovered)
        if v == nil or v == OMITTED then return v end
        return not v
    elseif name == "And" or name == "Or" then
        local a = Evaluate(args[1], secretNode, secretTrue, ignored, depth + 1, hovered)
        local b = Evaluate(args[2], secretNode, secretTrue, ignored, depth + 1, hovered)
        if a == OMITTED then return b end
        if b == OMITTED then return a end
        if name == "And" then
            if a == false or b == false then return false end
            if a == nil or b == nil then return nil end
            return true
        end
        if a == true or b == true then return true end
        if a == nil or b == nil then return nil end
        return false
    end
    if HasIgnored(node, ignored, 0) then return OMITTED end
    if node.inactive then return OMITTED end
    if node.paused or node.unavailable then return nil end
    local value = node:GetValue()
    if IsSecret(value) or type(value) ~= "boolean" then return nil end
    return value
end

local function HasNestedMouseover(node, ignored, depth)
    if not node or depth > 30 or ignored[node] then return false end
    if node.name == "Frame has Mouse Focus" then return true end
    -- A non-Boolean subtree with ignored leaves will itself be omitted.
    local name = node.name
    if name ~= "Condition" and name ~= "Not" and name ~= "And" and name ~= "Or"
       and HasIgnored(node, ignored, 0) then return false end
    for _, child in ipairs(node.Parameters or {}) do
        if HasNestedMouseover(child, ignored, depth + 1) then return true end
    end
    return false
end

local function CollectLeaves(node, secretNode, ignored, output, depth)
    if not node or depth > 30 or node == secretNode or ignored[node] then return end
    local name, args = node.name, node.Parameters or {}
    if name == "Condition" or name == "Not" or name == "And" or name == "Or" then
        for _, child in ipairs(args) do
            CollectLeaves(child, secretNode, ignored, output, depth + 1)
        end
    elseif not HasIgnored(node, ignored, 0) then
        output[#output + 1] = node
    end
end

local function RebindLeaves(state, settings)
    RemoveLeaves(state)
    local leaves = {}
    local seen = {}
    for _, trigger in ipairs(settings) do
        if state.handledTriggers[trigger] then
            local collected = {}
            CollectLeaves(trigger.Condition, state.source.node, state.ignored, collected, 0)
            for _, node in ipairs(collected) do
                if not seen[node] then
                    seen[node] = true
                    leaves[#leaves + 1] = node
                    node:AddListener(Gate.OnNormalChanged, state.region)
                end
            end
        end
    end
    state.leaves = leaves
end

local function Advance(branch, now)
    local motion = branch.motion
    if not motion or now < motion.begin then return false end
    local previous = branch.alpha
    if now >= motion.begin + motion.span then
        branch.alpha = motion.target
        branch.motion = nil
    else
        local fraction = (now - motion.begin) / motion.span
        branch.alpha = motion.from + (motion.target - motion.from) * fraction
    end
    return branch.alpha ~= previous
end

local function MakeBranch(alpha)
    return {alpha = alpha, refs = {}, ended = {}, proxies = {}, settings = {}, pendingRefs = {}}
end

local function SetupProxies(branch, settings)
    branch.settings.TriggerDefaults = settings.TriggerDefaults
    for i, trigger in ipairs(settings) do
        local proxy = branch.proxies[trigger]
        if not proxy then
            proxy = setmetatable({}, {__index = trigger})
            branch.proxies[trigger] = proxy
        end
        proxy.slot = i
        branch.settings[i] = proxy
    end
    branch.settings.Mouseover = settings.Mouseover and branch.proxies[settings.Mouseover] or nil
    for i = #settings + 1, #branch.settings do
        branch.settings[i], branch.pendingRefs[i] = nil, nil
    end
    for trigger, proxy in pairs(branch.proxies) do
        if branch.settings[proxy.slot] ~= proxy then
            branch.proxies[trigger] = nil
            branch.refs[trigger] = nil
            branch.ended[trigger] = nil
        end
    end
end

local function ResolveBranchRefs(state, fresh, settings, assumed)
    -- Resolve all references before changing state. A paused normal leaf must
    -- never leave a partially changed branch behind.
    local hovered = settings.Mouseover and (settings.Mouseover.refs or 0) > 0 or false
    for index, trigger in ipairs(settings) do
        local ref
        if trigger == state.trigger or state.handledTriggers[trigger] then
            ref = Evaluate(trigger.Condition, state.source.node, assumed,
                           state.ignored, 0, hovered)
            if ref == nil then return false end
            if ref == OMITTED then ref = false end
        elseif state.nestedMouseover and trigger == settings.Mouseover then
            -- The reserved Mouseover trigger becomes a source for the nested
            -- Boolean expression instead of an unconditional extra OR.
            ref = false
        else
            ref = trigger.refs and trigger.refs > 0 or false
        end
        fresh[index] = ref and 1 or 0
    end
    return true
end

local function BranchRefs(state, branch, settings, assumed, now, force)
    local fresh = branch.pendingRefs
    if not ResolveBranchRefs(state, fresh, settings, assumed) then return false end
    local changed, activated, ownsAlpha = false, false, false
    for index, trigger in ipairs(settings) do
        local nextRef = fresh[index]
        if nextRef > 0 and not Policy.IsConditionOnly(trigger) then
            ownsAlpha = true
        end
        local previous = branch.refs[trigger] or 0
        if previous ~= nextRef then
            changed = true
            if nextRef > 0 then
                activated = true
                branch.ended[trigger] = nil
            else
                branch.ended[trigger] = Policy.EndedAt(trigger, branch.alpha, now)
            end
            branch.refs[trigger] = nextRef
        end
        local proxy = branch.proxies[trigger]
        proxy.refs = nextRef
        proxy.lastFadeTime = branch.ended[trigger]
    end
    branch.ownsAlpha = ownsAlpha
    return changed or force, activated
end

-- Advance to the current alpha before applying reference changes. A reversal
-- starts there, even if the previous fade has not finished.
local function RefreshBranch(state, branch, settings, assumed, now, force)
    Advance(branch, now)
    local changed, activated = BranchRefs(state, branch, settings, assumed, now, force)
    if not changed then return end

    local target, seconds, delay, speed
    if activated then
        target, seconds, delay, speed = Policy.OnActivated(branch.settings, branch.alpha)
    else
        target, seconds, delay, speed = Policy.OnDeactivated(branch.settings, branch.alpha)
    end
    if target == nil then return end
    target = Clamp(target)
    delay = type(delay) == "number" and math.max(0, delay) or 0
    seconds = type(seconds) == "number" and seconds > 0 and seconds < math.huge and seconds or 0
    local motion = branch.motion
    -- Keep the original start time when the request matches the running motion.
    if motion and motion.target == target and motion.delay == delay and motion.speed == speed then return end
    local atTarget = math.abs(branch.alpha - target) < 1e-7
    if (delay == 0 and (seconds == 0 or atTarget)) or (motion and motion.target ~= target and atTarget) then
        branch.alpha = target
        branch.motion = nil
    else
        motion = motion or {}
        motion.from, motion.target, motion.begin, motion.span, motion.delay, motion.speed =
            branch.alpha, target, now + delay, seconds, delay, speed
        branch.motion = motion
    end
end

local function Warn(state, message)
    if state.warned then return end
    state.warned = true
    if Kong_Warning then Kong_Warning("Secret gate on %s: %s", tostring(state.region), message) end
end

local function DrawOrdinaryAlpha(region)
    local settings = Kong_Frames and Kong_Frames[region]
    if not settings or not writePlain then return end
    local restingAlpha = settings.TriggerDefaults.alphaOut
    local target = Policy.OnActivated(settings, restingAlpha)
    writePlain(region, target or restingAlpha)
end

local function MarkSecretWrite(region)
    addon.AlphaOwnership.MarkSecret(region)
    touchedBySecret[region] = true
    if addon.RelatedSecretWritten then addon.RelatedSecretWritten(region) end
    recovered[region] = nil
end

local function EvaluateCurve(state, trueAlpha, falseAlpha)
    local source, curve = state.source, state.curve
    local threshold = source.threshold
    if state.curveThreshold ~= threshold or state.curveTrue ~= trueAlpha or state.curveFalse ~= falseAlpha then
        -- An interrupted build must be retried, even if inputs return to their old values.
        state.curveThreshold = nil
        curve:ClearPoints()
        curve:AddPoint(0, trueAlpha)
        curve:AddPoint(threshold, falseAlpha)
        state.curveThreshold, state.curveTrue, state.curveFalse = threshold, trueAlpha, falseAlpha
    end
    if source.kind == "health" then return UnitHealthPercent(source.unit, true, curve) end
    return UnitPowerPercent("player", source.power, false, curve)
end

local function Draw(state, sampledNode, sampledResult)
    if not Kong_Settings or not Kong_Settings.enabled or state.suspended
        or addon.UsesPreviewAlpha(state.region)
        or not safeRegion or safeRegion(state.region) then return end
    if state.source.kind == "power" then
        if not HasPlayerPower(state.source.power) then
            -- A form switch can remove the resource between Sync and Draw.
            DrawOrdinaryAlpha(state.region)
            return
        end
    elseif state.source.unit == "pet" and not HasPet() then
        DrawOrdinaryAlpha(state.region)
        return
    end
    local falseAlpha = Clamp(state.off.alpha)
    local trueAlpha = Clamp(state.on.alpha)
    if addon.ResolveRelatedSecretAlpha then
        trueAlpha, falseAlpha = addon.ResolveRelatedSecretAlpha(state.region, trueAlpha, falseAlpha,
            state.on.ownsAlpha, state.off.ownsAlpha)
        if trueAlpha == nil then return end
    end
    if state.source.kind == "range" then
        local result = sampledResult
        if sampledNode ~= state.source.node then result = Conditions.ReadVisualSpellRange(state.source.node) end
        if IsSecret(result) then
            local ok = pcall(state.region.SetAlphaFromBoolean, state.region, result, trueAlpha, falseAlpha)
            if ok then MarkSecretWrite(state.region)
            else Warn(state, "SetAlphaFromBoolean rejected protected spell range.") end
        end
        return
    end
    if math.abs(falseAlpha - trueAlpha) < 1e-7 or state.source.threshold == 0 then
        if writePlain then writePlain(state.region, falseAlpha) end
        return
    end
    local ok, result = pcall(EvaluateCurve, state, trueAlpha, falseAlpha)
    if not ok or (not IsSecret(result) and (type(result) ~= "number" or not (result >= 0 and result <= 1))) then
        if state.source.unit == "pet" then DrawOrdinaryAlpha(state.region) end
        Warn(state, "curve evaluation did not return a usable alpha.")
        return
    end
    -- A secret result must go directly to the C++ alpha sink. No GetAlpha(),
    -- type(), arithmetic, formatting, or Lua Boolean evaluation of result.
    local wrote, err = addon.AlphaOwnership.Write(state.region, result)
    if not wrote then
        if state.source.unit == "pet" then DrawOrdinaryAlpha(state.region) end
        local detail = not IsSecret(err) and type(err) == "string" and ": " .. err or "."
        Warn(state, "SetAlpha rejected curve result" .. detail)
    else
        MarkSecretWrite(state.region)
    end
end

-- Both paths advance to the same clock. A fresh range sample can draw
-- the current fade position before OnUpdate without keeping its value.
local function AdvanceBoth(state, now)
    local moved = Advance(state.off, now)
    return Advance(state.on, now) or moved
end

local function StepTransitions(now)
    for region, state in pairs(activeTransitions) do
        if AdvanceBoth(state, now) then Draw(state) end
        if not state.off.motion and not state.on.motion then
            activeTransitions[region] = nil
        end
    end
    RefreshDriver()
end

function Gate.OnUpdate()
    local first = next(activeTransitions)
    if first and next(activeTransitions, first) then
        -- Only public target metadata can be shared across protected fades.
        Conditions.WithReadBatch(StepTransitions, clock())
    else
        StepTransitions(clock())
    end
end

local function RebuildAnimation(state, settings, force)
    local now = clock()
    SetupProxies(state.off, settings)
    SetupProxies(state.on, settings)
    RefreshBranch(state, state.off, settings, false, now, force)
    RefreshBranch(state, state.on, settings, true, now, force)
    if state.off.motion or state.on.motion then activeTransitions[state.region] = state
    else activeTransitions[state.region] = nil end
    RefreshDriver()
end

RemoveLeaves = function(state)
    for _, node in ipairs(state.leaves or {}) do
        if node.ValueListeners then
            pcall(node.RemoveListener, node, Gate.OnNormalChanged)
        end
    end
    state.leaves = nil
end

-- Curve ownership can replace the Boolean event stream only while every
-- reader on the path from this leaf to its root is part of the same gate.
local visualNodes = setmetatable({}, {__mode = "k"})
local noEvents = {}

local function SoleListener(node, callback, owner)
    local listeners = node.ValueListeners
    local entries = listeners and listeners[callback]
    return entries and next(listeners) == callback and next(listeners, callback) == nil
        and next(entries) == 1 and next(entries, 1) == nil and entries[1][1] == owner
end

local function Covered(source)
    if source.kind == "health" then
        if source.unit == "player" then return playerHealthReady end
        return eventNeeds.petHealth and not globalPetEvents.UNIT_HEALTH
            and not globalPetEvents.UNIT_MAXHEALTH and not globalPlayerEvents.UNIT_PET
    end
    return source.kind == "power" and source.fixedPower ~= nil and eventNeeds.power
        and not globalPlayerEvents.UNIT_POWER_UPDATE and not globalPlayerEvents.UNIT_MAXPOWER
        and not globalPlayerEvents.UNIT_DISPLAYPOWER
end

local function UpdateVisualEvents(node)
    local state = visualNodes[node]
    if not state then return end
    local path, leaf = state.visualPath, state.source.node
    local exclusive = Covered(state.source) and SoleListener(path[1], addon.OnConditionStateChange, state.region)
    for i = 2, #path do
        if not exclusive then break end
        local parent, child = path[i-1], path[i]
        exclusive = (parent.Parameters[1] == child or parent.Parameters[2] == child)
            and SoleListener(child, parent.SetValue, parent)
    end
    if Conditions:UseEvents(leaf, exclusive and noEvents or nil) and not exclusive then
        leaf:SetValue()
    end
end

for _, name in ipairs({"Condition", "And", "Or", "Not", "Unit Health is Low", "Unit Power is Low"}) do
    Conditions.Parameters[name].OnValueListenersChanged = UpdateVisualEvents
end

local function ClearPath(path)
    for i = #path, 1, -1 do
        visualNodes[path[i]] = nil
        path[i] = nil
    end
end

local function ReleaseVisual(state)
    if not state or not state.visualPath then return end
    ClearPath(state.visualPath)
    state.visualPath = nil
    local leaf = state.source.node
    if Conditions:UseEvents(leaf) then leaf:SetValue() end
end

local function FindPath(node, leaf, path, depth)
    if not node or depth > 30 or not Conditions:IsActive(node) then return false end
    path[depth] = node
    if node == leaf then return true end
    local name = node.name
    if name == "Condition" or name == "Not" or name == "And" or name == "Or" then
        for _, child in ipairs(node.Parameters) do
            if FindPath(child, leaf, path, depth + 1) then return true end
        end
    end
    path[depth] = nil
    return false
end

local function BindVisual(state)
    local source, root = state.source, state.trigger.Condition
    local leaf = source.node
    local operand = leaf.Parameters[source.kind == "power" and 2 or 1]
    if root.name ~= "Condition" or not Covered(source) or not operand
        or operand.name ~= (source.unit == "pet" and "Pet" or "Player") then
        return ReleaseVisual(state)
    end
    local path = state.visualPath or {}
    ClearPath(path)
    state.visualPath = path
    if not FindPath(root, leaf, path, 1) then return ReleaseVisual(state) end
    for _, node in ipairs(path) do visualNodes[node] = state end
    UpdateVisualEvents(root)
end

-- A nil alpha releases ownership without a write. Zero is a valid fallback.
local function StopGate(region, alpha)
    local state = states[region]
    if not state then return end
    ReleaseVisual(state)
    if addon.RelatedSecretStopped then addon.RelatedSecretStopped(region) end
    ForgetAnimation(region)
    RemoveLeaves(state)
    states[region], curveStates[region] = nil, nil
    local key = state.curveUnit
    if key then curveCounts[key] = curveCounts[key] - 1 end
    -- The alpha Secret Aspect cannot be cleared by SetAlpha(1). Kong can
    -- resume its plain controller only from a KNOWN alpha that it writes.
    touchedBySecret[region] = true
    recovered[region] = nil
    if alpha ~= nil and writePlain and writePlain(region, alpha) then
        lastPlainAlpha[region] = alpha
        recovered[region] = true
    end
end

local roots = setmetatable({}, {__mode = "k"})
local warnedInvalid = setmetatable({}, {__mode = "k"})
local skippedRules = setmetatable({}, {__mode = "k"})
local function UnbindRoots(region)
    local subscribed = roots[region]
    if not subscribed then return end
    for condition in pairs(subscribed) do
        if condition.StructureListeners then
            pcall(condition.RemoveStructureListener, condition, Gate.OnStructureChanged)
        end
    end
    roots[region] = nil
end

function Gate.Configure(regionGuard, plainWriter, plainResumer)
    safeRegion, writePlain, resumePlain = regionGuard, plainWriter, plainResumer
end

function Gate.RecordPlain(region, alpha)
    if touchedBySecret[region] or states[region] then
        lastPlainAlpha[region] = alpha
        -- During a gate, the real current alpha may be either secret branch;
        -- only a successful write AFTER unbinding is a usable recovery point.
        recovered[region] = not states[region]
    end
end

function Gate.KnownAlpha(region)
    if states[region] or not recovered[region] then return nil end
    return lastPlainAlpha[region]
end

function Gate.NeedsPlainRecovery(region)
    return touchedBySecret[region] and not states[region] and not recovered[region]
end

function Gate.IsActive(region)
    return states[region] ~= nil
end

function Gate.IsGateTrigger(region, trigger)
    local state = states[region]
    return (skippedRules[region] and skippedRules[region][trigger] ~= nil)
        or (state ~= nil and state.handledTriggers[trigger] == true)
end

-- BindRangeNodes resets each owner to true before selection. Only a
-- temporary access failure needs another selection on a same-mode sample.
local function RangeUnavailable(source, region)
    if source.mode == "invalid" then return true end
    if not region then return false end
    if not safeRegion then return true end
    if safeRegion(region) then
        rangeOwners[source.node][region] = "retry"
        return true
    end
    return type(region.SetAlphaFromBoolean) ~= "function"
end

local function ValidateCandidates(candidates, ignored, invalid, inactive)
    -- Validate the path to each potential source while masking the other
    -- inputs. A broken path or missing resource suspends the whole rule.
    for _, item in ipairs(candidates) do
        if not invalid[item.trigger] and inactive[item.trigger] ~= "unavailable_range" then
            ignored[item.node] = nil
            local valid, found = ValidExpression(item.trigger.Condition, item.node, ignored, 0)
            ignored[item.node] = true
            if not item.source or not valid or not found then
                invalid[item.trigger] = item.node
            elseif not inactive[item.trigger] then
                inactive[item.trigger] = UnavailableResource(item.source)
            end
        end
    end
end

-- Profile warnings need eligibility only. Build masks per call because a
-- nested sync must never overwrite another region's unfinished selection.
local function ClassifyCandidates(candidates, region)
    local invalid, inactive, ignored = {}, {}, {}
    for _, item in ipairs(candidates) do
        ignored[item.node] = true
        local source = item.source
        if source and source.kind == "range" and RangeUnavailable(source, region) then
            inactive[item.trigger] = "unavailable_range"
        end
    end
    ValidateCandidates(candidates, ignored, invalid, inactive)
    return invalid, inactive, ignored
end

-- Live frames and detached drafts use the same first eligible input.
local function SelectCandidates(candidates, reasons, region)
    local invalid, inactive, ignored = ClassifyCandidates(candidates, region)
    local candidate
    for _, item in ipairs(candidates) do
        local reason
        if invalid[item.trigger] or inactive[item.trigger] then
            ignored[item.trigger.Condition] = true
            reason = invalid[item.trigger] and "invalid_secret" or inactive[item.trigger]
        elseif candidate then
            reason = "extra"
        else
            candidate = item
            ignored[item.node] = nil
        end
        if reasons and not reasons[item.node] then reasons[item.node] = reason end
    end
    return candidate, invalid, inactive, ignored
end

local function CollectTrigger(trigger, candidates, watched)
    if trigger.Condition._legacyPause then return end
    Collect(trigger.Condition, candidates, 0, watched, trigger)
end

-- Use the runtime rules for the one-time warning, even for unloaded frames.
function Gate.CountMultipleInProfile(records)
    if not supported or type(records) ~= "table" then return 0 end
    local count = 0
    for _, frameRecord in ipairs(records) do
        local candidates = {}
        for _, trigger in ipairs(frameRecord) do CollectTrigger(trigger, candidates) end
        if #candidates > 1 then
            local invalid, inactive = ClassifyCandidates(candidates)
            local usable = 0
            for _, item in ipairs(candidates) do
                if not invalid[item.trigger] and not inactive[item.trigger] then usable = usable + 1 end
            end
            if usable > 1 then count = count + 1 end
        end
    end
    return count
end

-- A draft cannot sample protected range. Follow the same rule and operand
-- order as Collect, stopping at the first eligible resource or earlier range.
local function EarlierRange(node, selected, depth)
    if not node or depth > 30 then return end
    if node == selected then return false end
    if Conditions.IsVisualSpellRange(node) then return true end
    local def = Conditions.Parameters[node.name]
    for i in ipairs(def and def.ParameterTypes or {}) do
        local found = EarlierRange(node.Parameters and node.Parameters[i], selected, depth + 1)
        if found ~= nil then return found end
    end
end

local function RangeMayLead(settings, first, invalid, inactive)
    if not first then return false end
    for _, trigger in ipairs(settings) do
        if not trigger.Condition._legacyPause and not invalid[trigger] and not inactive[trigger] then
            local earlier = EarlierRange(trigger.Condition, first.node, 0)
            if earlier ~= nil then return earlier end
        end
    end
    return false
end

function Gate.Preview(settings)
    local candidates, reasons = {}, {}
    for _, trigger in ipairs(settings or {}) do
        if supported then CollectTrigger(trigger, candidates) end
        PreviewPower(trigger.Condition, reasons, 0, supported and IsOrdinarySecondaryLow or nil)
    end
    if not supported then return {reasons = reasons} end
    local first, invalid, inactive = SelectCandidates(candidates, reasons)
    return {reasons = reasons, first = first and first.node, trigger = first and first.trigger,
        rangeMayLead = RangeMayLead(settings, first, invalid, inactive),
        invalidRules = invalid, inactiveRules = inactive, supported = true}
end

local function BindRangeNodes(region, nextNodes)
    for node in pairs(rangeNodes[region] or {}) do
        if not nextNodes or not nextNodes[node] then
            local owners = rangeOwners[node]
            owners[region] = nil
            if not next(owners) then rangeOwners[node] = nil end
        end
    end
    for node in pairs(nextNodes or {}) do
        local owners = rangeOwners[node]
        if not owners then
            owners = setmetatable({}, {__mode = "k"})
            rangeOwners[node] = owners
        end
        owners[region] = true
    end
    rangeNodes[region] = nextNodes and next(nextNodes) and nextNodes or nil
end

local function RestoreReleasedTriggers(settings, state, skipped, handled)
    if not state and not skipped then return end
    for _, trigger in ipairs(settings) do
        if not handled[trigger] and ((state and state.handledTriggers[trigger]) or (skipped and skipped[trigger])) then
            local root = trigger.Condition
            local matches = not root.paused and root:IsMet()
            trigger.refs, trigger.conditionActive, trigger.lastFadeTime = matches and 1 or 0, not not matches, nil
        end
    end
end

local function PlainRangeAlpha(region, settings)
    if not safeRegion or safeRegion(region) then return end
    if addon.UsesPreviewAlpha(region) then return 1 end
    local ok, alpha = pcall(region.GetAlpha, region)
    if ok and not IsSecret(alpha) and type(alpha) == "number" then return Clamp(alpha) end
    -- A native Secret write can permanently hide the currently displayed
    -- alpha. In that case resume from the target of the current plain rules.
    local resting = settings.TriggerDefaults.alphaOut
    return Policy.OnActivated(settings, resting) or resting
end

local function SyncSubscriptions(region, settings)
    -- Listen to ALL root structures, including normal triggers. A user may
    -- insert a Low leaf via KongConfig without adding a new trigger.
    local subscribed = roots[region] or {}
    roots[region] = subscribed
    local newRoots = {}
    local candidates, watched = {}, {}
    for _, trigger in ipairs(settings) do
        local root = trigger.Condition
        if root then
            newRoots[root] = true
            if not subscribed[root] then
                root:AddStructureListener(Gate.OnStructureChanged, region)
                subscribed[root] = true
            end
            CollectTrigger(trigger, candidates, watched)
        end
    end
    BindRangeNodes(region, watched)
    for root in pairs(subscribed) do
        if not newRoots[root] then
            if root.StructureListeners then
                pcall(root.RemoveStructureListener, root, Gate.OnStructureChanged)
            end
            subscribed[root] = nil
        end
    end
    return candidates
end

local function UpdateSkippedRules(region, invalid, inactive)
    if next(invalid) and not warnedInvalid[region] and Kong_Warning then
        Kong_Warning("Skipped an unsupported Secret rule on frame: %s", tostring(region))
    end
    warnedInvalid[region] = next(invalid) and true or nil
    for trigger in pairs(invalid) do inactive[trigger] = true end
    skippedRules[region] = next(inactive) and inactive or nil
    for trigger in pairs(inactive) do
        trigger.refs, trigger.conditionActive, trigger.lastFadeTime = 0, false, nil
    end
end

-- Live subscriptions include temporarily unavailable resources so the rule
-- can recover. Draft previews and profile warnings never own these watches.
local function LiveWatches(candidates)
    local handled, hasPower, hasPet = {}
    for _, item in ipairs(candidates) do
        handled[item.trigger] = true
        local source = item.source
        if source and source.kind ~= "range" then
            if source.kind == "power" and (source.power == nil or addon.Client.SupportsPower(source.power)) then
                hasPower = true
            elseif source.unit == "pet" then
                hasPet = true
            end
        end
    end
    return handled, hasPower, hasPet
end

local function UpdateSelection(region, settings, candidates)
    -- Deterministic precedence among APPLICABLE leaves: trigger order, then
    -- depth-first parameter order. Only supported, available rules use the slot.
    local handledTriggers, hasPower, hasPet = LiveWatches(candidates)
    local candidate, invalid, inactive, ignored = SelectCandidates(candidates, nil, region)
    local state = states[region]
    if state and state.visualPath and (not candidate or candidate.source.node ~= state.source.node
        or candidate.trigger ~= state.trigger or candidate.source.unit ~= state.source.unit) then
        ReleaseVisual(state)
    end
    RestoreReleasedTriggers(settings, state, skippedRules[region], handledTriggers)
    powerRegions[region] = hasPower and settings or nil
    petRegions[region] = hasPet and settings or nil
    UpdateSkippedRules(region, invalid, inactive)
    if candidate then
        -- A formerly readable condition can still have ordinary activation refs.
        for trigger in pairs(handledTriggers) do
            trigger.refs, trigger.conditionActive = 0, false
        end
    end
    return state, candidate, ignored, handledTriggers
end

local function UsesNestedMouseover(handledTriggers, ignored)
    for trigger in pairs(handledTriggers) do
        if HasNestedMouseover(trigger.Condition, ignored, 0) then return true end
    end
    return false
end

local function CanReuseGate(state, candidate)
    return state and state.trigger == candidate.trigger
        and state.source.node == candidate.source.node
        and state.source.unit == candidate.source.unit
        and state.source.threshold == candidate.source.threshold
        and state.source.power == candidate.source.power
end

local function RebindGate(state, settings, candidate, ignored, handledTriggers)
    -- Switching between fixed and automatic power can keep the same ID.
    state.source.fixedPower = candidate.source.fixedPower
    state.ignored = ignored
    state.handledTriggers = handledTriggers
    state.nestedMouseover = UsesNestedMouseover(handledTriggers, ignored)
    -- An ordinary sibling may have changed while the selected leaf survived.
    RebindLeaves(state, settings)
    RefreshEvents()
    BindVisual(state)
end

local function CreateGate(region, settings, state, candidate, ignored, handledTriggers)
    local inheritedAlpha = state and state.off.alpha or nil
    StopGate(region, 1)
    -- Cancel plain fades before the curve takes ownership of alpha.
    if addon.FadeController then addon.FadeController.Cancel(region) end
    -- In clients where the health/power value happens to be readable, the
    -- normal condition engine may have set refs before the visual gate bound.
    candidate.trigger.refs = 0
    candidate.trigger.conditionActive = false
    if inheritedAlpha == nil and safeRegion and not safeRegion(region) and region.GetAlpha then
        local ok, value = pcall(region.GetAlpha, region)
        if ok and not IsSecret(value) and type(value) == "number" then
            inheritedAlpha = Clamp(value)
        end
    end
    inheritedAlpha = inheritedAlpha or lastPlainAlpha[region] or 1
    local curve
    if candidate.source.kind ~= "range" then
        curve = C_CurveUtil.CreateCurve()
        curve:SetType(Enum.LuaCurveType.Step)
    end
    local nestedMouseover = UsesNestedMouseover(handledTriggers, ignored)
    pendingPlainRecovery[region] = nil
    state = {region = region, trigger = candidate.trigger, source = candidate.source,
             ignored = ignored, handledTriggers = handledTriggers,
             nestedMouseover = nestedMouseover,
             off = MakeBranch(inheritedAlpha), on = MakeBranch(inheritedAlpha), curve = curve}
    states[region] = state
    if curve then
        local key = candidate.source.kind == "power" and "power" or candidate.source.unit
        state.curveUnit = key
        curveCounts[key] = curveCounts[key] + 1
        curveStates[region] = state
    end
    RefreshEvents()
    RebindLeaves(state, settings)
    BindVisual(state)
    return state
end

--- Reconcile subscriptions and display ownership for a live region.
---@param region KongRegion
---@param settings KongFrameSettings|nil
---@param resourceRecheck? boolean
---@param sampledNode? KongCondition
---@param sampledResult? any # May be restricted. Never inspect it for diagnostics.
---@return boolean bound
function Gate.Sync(region, settings, resourceRecheck, sampledNode, sampledResult)
    if not supported or not settings then return false end
    if not Kong_Settings or not Kong_Settings.enabled then Gate.UnbindKeepingAlpha(region); return false end
    if addon.CanRunSecretFade and not addon.CanRunSecretFade(region) then Gate.UnbindKeepingAlpha(region); return false end
    if settings.managementEnabled == false or settings._legacyBlocked or settings.justHide then Gate.Unbind(region); return false end

    local candidates = SyncSubscriptions(region, settings)
    local state, candidate, ignored, handledTriggers = UpdateSelection(region, settings, candidates)
    if not candidate then
        local alpha
        if state and state.source.kind == "range" then alpha = PlainRangeAlpha(region, settings) end
        StopGate(region, alpha or 1)
        RefreshEvents()
        return false
    end

    local reuse = CanReuseGate(state, candidate)
    if reuse then
        RebindGate(state, settings, candidate, ignored, handledTriggers)
        if state.suspended then return true end
    else
        state = CreateGate(region, settings, state, candidate, ignored, handledTriggers)
        if not Kong_Settings or not Kong_Settings.enabled then
            state.suspended = "reset"
            return true
        elseif addon.UsesPreviewAlpha(region) then
            Gate.SetConstant(region, 1)
            return true
        end
    end
    RebuildAnimation(state, settings, not reuse or not resourceRecheck)
    Draw(state, sampledNode, sampledResult)
    return true
end

function Gate.OnRangeSample(node, previous, mode, result)
    local owners = rangeOwners[node]
    if not owners or not Kong_Frames then return end
    for region, status in pairs(owners) do
        local settings = Kong_Frames[region]
        if settings then
            if previous ~= mode or (status == "retry" and safeRegion and not safeRegion(region)) then
                if not Gate.Sync(region, settings, false, node, result) and resumePlain then
                    resumePlain(region)
                end
            else
                local state = states[region]
                if state and state.source.node == node then
                    if activeTransitions[region] then AdvanceBoth(state, clock()) end
                    Draw(state, node, result)
                end
            end
        end
    end
end

function Gate.OnNormalChanged(region)
    Gate.Refresh(region)
end

function Gate.OnStructureChanged(region)
    if Kong_Frames and Kong_Frames[region] then
        local hadSecretRules = states[region] or skippedRules[region]
        -- Sync already rebuilds and draws a bound gate on a structural edit.
        if Gate.Sync(region, Kong_Frames[region]) then return end
        if resumePlain and (hadSecretRules or skippedRules[region]) then
            resumePlain(region)
        end
    end
end

function Gate.Refresh(region, force)
    local state = states[region]
    local settings = Kong_Frames and Kong_Frames[region]
    if not state or not settings or not Kong_Settings or not Kong_Settings.enabled then return false end
    if addon.UsesPreviewAlpha(region) or state.suspended then return true end
    if safeRegion and safeRegion(region) then return true end
    RebuildAnimation(state, settings, force)
    Draw(state)
    return true
end

function Gate.Redraw(region)
    local state = states[region]
    if state then Draw(state) end
end

RefreshResource = function(kind, unit, power)
    if not Kong_Settings or not Kong_Settings.enabled then return end
    for _, state in pairs(curveStates) do
        local source = state.source
        if source.kind == kind and source.unit == unit
            and (power == nil or source.fixedPower == nil or source.fixedPower == power) then
            Draw(state)
        end
    end
end

function Gate.SetConstant(region, alpha)
    local state = states[region]
    if not state or IsSecret(alpha) or type(alpha) ~= "number" then return false end
    alpha = Clamp(alpha)
    ForgetAnimation(region)
    state.suspended = "reset"
    state.off.motion, state.on.motion = nil, nil
    state.off.alpha, state.on.alpha = alpha, alpha
    if writePlain then writePlain(region, alpha) end
    return true
end

function Gate.Resume(region)
    local state = states[region]
    if not state then return false end
    if not state.suspended then return Gate.Refresh(region) end
    if not Kong_Settings or not Kong_Settings.enabled
        or (safeRegion and safeRegion(region))
        or addon.UsesPreviewAlpha(region) then return true end
    local reset = state.suspended == "reset"
    state.suspended = nil
    if reset then
        -- The config preview replaced both branch alphas. Rebuild from it.
        state.off.refs, state.on.refs = {}, {}
        state.off.ended, state.on.ended = {}, {}
    end
    return Gate.Refresh(region, reset)
end

function Gate.Suspend(region, resetToOne)
    local state = states[region]
    if state then
        ForgetAnimation(region)
        if resetToOne then
            state.off.motion, state.on.motion = nil, nil
            state.off.alpha, state.on.alpha = 1, 1
            state.suspended = "reset"
        elseif not state.suspended then
            -- Block writes while the region is unsafe. Keep its absolute fade deadlines.
            state.suspended = "blocked"
        end
    end
end

function Gate.Unbind(region, restoreNeutralAlpha)
    local alpha
    if restoreNeutralAlpha ~= false then alpha = 1 end
    StopGate(region, alpha)
    UnbindRoots(region)
    BindRangeNodes(region)
    powerRegions[region] = nil
    petRegions[region] = nil
    skippedRules[region] = nil
    pendingPlainRecovery[region] = nil
    RefreshEvents()
end

-- Cleanup during a handoff or a blocked write must leave alpha untouched.
function Gate.UnbindKeepingAlpha(region)
    Gate.Unbind(region, false)
end

-- Rebind when a resource or the player's pet changes availability, rather
-- than on every health or power event.
local function RecheckResources(power, pet)
    if power then addon.Conditions.InvalidatePrimaryPower() end
    if not Kong_Frames then return end
    local pending = {}
    local function Gather(watched)
        for region, settings in pairs(watched) do
            if Kong_Frames[region] == settings then
                pending[region] = settings
            else
                watched[region] = nil
            end
        end
    end
    if power then Gather(powerRegions) end
    if pet then Gather(petRegions) end
    for region, settings in pairs(pending) do
        local wasActive = states[region] ~= nil
        if Gate.Sync(region, settings, true) then
            pendingPlainRecovery[region] = nil
        else
            if wasActive then pendingPlainRecovery[region] = true end
            if pendingPlainRecovery[region] and resumePlain then
                -- StopGate may have failed to restore Alpha in combat on a
                -- protected region. Keep retrying on PLAYER_REGEN_ENABLED.
                if not recovered[region] and writePlain and writePlain(region, 1) then
                    lastPlainAlpha[region] = 1
                    recovered[region] = true
                end
                if recovered[region] then
                    pendingPlainRecovery[region] = nil
                    resumePlain(region)
                end
            end
        end
    end
    RefreshEvents()
end

-- Only used if BOTH registration methods fail for a unit event.
-- One deadline covers all affected curves and is released on unbind.
PollMissingEvents = function()
    if unavailableEvents.playerHealth then RefreshResource("health", "player") end
    if unavailableEvents.powerChanges or unavailableEvents.petChanges then
        RecheckResources(unavailableEvents.powerChanges, unavailableEvents.petChanges)
    end
    if unavailableEvents.petHealth and not unavailableEvents.petChanges then RefreshResource("health", "pet") end
    if unavailableEvents.power and not unavailableEvents.powerChanges then RefreshResource("power", "player") end
    if next(unavailableEvents) then Conditions:Schedule(unavailableEvents, 1, PollMissingEvents, true) end
end

frame:SetScript("OnEvent", function(_, event, unit, token)
    if not MatchesUnit(globalPlayerEvents, event, unit, "player") then return end
    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        RefreshResource("health", "player")
    elseif event == "UNIT_POWER_UPDATE" then
        RefreshResource("power", "player", Conditions.PowerFromToken(token))
    elseif event == "UNIT_MAXPOWER" or event == "UNIT_DISPLAYPOWER" then
        RecheckResources(true, false)
    elseif event == "UNIT_PET" then
        RecheckResources(false, true)
    elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
        RecheckResources(next(powerRegions) ~= nil, next(petRegions) ~= nil)
        RefreshResource("health", "player")
    elseif event ~= "PLAYER_SPECIALIZATION_CHANGED" or IsSecret(unit) or unit == nil or unit == "player" then
        RecheckResources(next(powerRegions) ~= nil, false)
        RefreshResource("health", "player")
    end
end)
