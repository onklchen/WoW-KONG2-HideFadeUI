-- Only the persisted condition IDs are part of the legacy profile contract.
local _, A = ...
local Conditions, chat = A.Conditions, A.ChatWindows
local readable, secret = A.RegionAccess.CanRead, Conditions.IsSecretValue
local recent, typing = {}, {}
local lineHooks, inputHooks = setmetatable({}, {__mode="k"}), setmetatable({}, {__mode="k"})
local lastLine, hasDelivery, focused, hasInput, waiting
local alarm = {receivesUpdates = true, updatePeriod = .1}

-- Every duration shares the same start time. A burst only changes lastLine.
-- Keep durations in the subscription map, never on a saved condition.
local Expire
local function Arm(remaining)
    if Conditions:HasScheduledWithin(alarm, remaining) then return end
    local ok, scheduled = pcall(Conditions.Schedule, Conditions, alarm, remaining, Expire)
    if ok and scheduled then return end
    if not ok then Conditions:CancelScheduled(alarm) end
    local due = GetTime() + remaining
    if not Conditions.UpdateListeners[alarm] or due < Conditions.UpdateListeners[alarm] then
        Conditions:SetSourcePolling(alarm, true, due)
    end
end

Expire = function()
    if Conditions.UpdateListeners[alarm] then Conditions:SetSourcePolling(alarm, false) end
    if not lastLine then return end
    local now, earliest = GetTime()
    for node, duration in pairs(recent) do
        if type(duration) == "number" and node.value == true and not node.paused then
            local deadline = lastLine + duration
            if deadline <= now then node:SetValue()
            elseif not earliest or deadline < earliest then earliest = deadline end
        end
    end
    if earliest and next(recent) then Arm(earliest - now) end
end
alarm.OnUpdate = Expire

local function Within(node)
    local duration = node.Parameters[1]:GetValue()
    if not hasDelivery or secret(duration) or type(duration) ~= "number"
        or duration ~= duration or duration == math.huge or duration < 0 then return Conditions.PAUSED end
    if recent[node] then recent[node] = duration end
    if duration == 0 then return false end
    local remaining = lastLine and (lastLine + duration - GetTime()) or 0
    if remaining <= 0 then
        if recent[node] then waiting = true end
        return false
    end
    if recent[node] then Arm(remaining) end
    return true
end

-- Ignore the message arguments, including any restricted text.
local function Delivered(window)
    if not next(recent) or secret(window) or rawequal(window, COMBATLOG) then return end
    local now = GetTime()
    if lastLine == now then return end
    lastLine = now
    if not waiting then return end
    waiting = nil
    local shortest
    for node, duration in pairs(recent) do
        if node.value ~= true and not node.paused and not node.inactive
            and type(duration) == "number" and duration > 0 then
            if not shortest or duration < shortest then shortest = duration end
            node:SetValue(true)
        end
    end
    if shortest and next(recent) then Arm(shortest) end
end

local function FocusState()
    if not hasInput then return Conditions.PAUSED end
    if type(GetCurrentKeyBoardFocus) == "function" then
        local ok, box = pcall(GetCurrentKeyBoardFocus)
        if not ok or secret(box) then return Conditions.PAUSED end
        if box == nil then return false end
        if not readable(box) then return Conditions.PAUSED end
        local state = inputHooks[box]
        if state and not (state.gained and state.lost) then return Conditions.PAUSED end
        return state ~= nil
    end
    local unknown
    for box in pairs(inputHooks) do
        if readable(box) then
            local ok, value = pcall(box.HasFocus, box)
            if not ok or secret(value) then unknown = true
            elseif value then return true end
        end
    end
    return unknown and Conditions.PAUSED or false
end

local function OnFocus()
    if not next(typing) then return end
    local current = FocusState()
    if focused == current then return end
    focused = current
    for node in pairs(typing) do node:SetValue(current) end
end

-- Attach delivery and typing hooks on demand. Track each focus event separately
-- so a later scan can retry one failed hook without duplicating its partner.
local function Attach(window)
    if not readable(window) then return end
    if next(recent) and not rawequal(window, COMBATLOG) then
        if not lineHooks[window] and type(window.AddMessage) == "function" and type(hooksecurefunc) == "function" then
            local ok, result = pcall(hooksecurefunc, window, "AddMessage", Delivered)
            if ok and result ~= false then lineHooks[window] = true end
        end
        if lineHooks[window] then hasDelivery = true end
    end
    if not next(typing) then return end
    local okName, name = pcall(window.GetName, window)
    local box = chat.Input(window, okName and name)
    if not box then return end
    if type(box.HookScript) ~= "function" then return end
    local state = inputHooks[box] or {}
    inputHooks[box] = state
    if not state.gained then
        local ok, result = pcall(box.HookScript, box, "OnEditFocusGained", OnFocus)
        state.gained = ok and result ~= false
    end
    if not state.lost then
        local ok, result = pcall(box.HookScript, box, "OnEditFocusLost", OnFocus)
        state.lost = ok and result ~= false
    end
    if state.gained and state.lost then hasInput = true end
end

local function Discover()
    local before = hasDelivery
    hasDelivery, hasInput = false, false
    chat.Visit(Attach)
    if before ~= hasDelivery then
        for node in pairs(recent) do node:SetValue() end
    end
    OnFocus()
end

local function Begin(set, node)
    local first = not next(set)
    set[node] = true
    if first then
        chat.observe = Discover
        chat.Watch()
        Discover()
    end
end

local function Finish(set, node)
    set[node] = nil
    if next(set) then return end
    if set == recent then
        Conditions:CancelScheduled(alarm)
        Conditions:SetSourcePolling(alarm, false)
        lastLine, hasDelivery, waiting = nil, nil, nil
    else
        focused, hasInput = nil, nil
    end
    if not next(recent) and not next(typing) then
        chat.observe = nil
        chat.Watch()
    end
end

Conditions:RegisterParameter("Message Received in Chat", {
    type = "Truth", category = "Misc", ParameterTypes = {"Number"},
    Init = function(self, create) self:SetParameter(1, create("User-Entered Number", 10)) end,
    OnActivate = function(self) Begin(recent, self) end,
    OnDeactivate = function(self) Finish(recent, self) end,
    Call = Within,
})

Conditions:RegisterParameter("Player is Typing in Chat", {
    type = "Truth", category = "Misc",
    OnActivate = function(self) Begin(typing, self) end,
    OnDeactivate = function(self) Finish(typing, self) end,
    Call = function()
        if focused == Conditions.PAUSED then focused = Conditions.ReadOnce(FocusState, FocusState) end
        return focused
    end,
})
