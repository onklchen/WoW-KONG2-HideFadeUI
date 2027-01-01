-- Chat Windows
do
    -- Share window discovery between chat rules and optional frame links.
    local _, A = ...
    local readable, secret = A.RegionAccess.CanRead, A.Conditions.IsSecretValue
    local chat = {LinkOption = "linkChatParts", InheritedStrip = "strip"}
    A.ChatWindows = chat

    function chat.Visit(visit)
        local native = type(FCF_IterateActiveChatWindows) == "function" and pcall(FCF_IterateActiveChatWindows, visit)
        if not native then
            for i = 1, NUM_CHAT_WINDOWS or 10 do
                local window = _G["ChatFrame" .. i]
                if readable(window) then visit(window, i) end
            end
        end
        -- Temporary whispers can have indices beyond the permanent window limit.
        if type(CHAT_FRAMES) == "table" then
            for _, name in ipairs(CHAT_FRAMES) do
                if not secret(name) and type(name) == "string" then
                    local window = _G[name]
                    if readable(window) and (not native or (not secret(window.isTemporary) and window.isTemporary)) then
                        visit(window)
                    end
                end
            end
        end
    end

    function chat.Input(window, name)
        local box = window.editBox
        if readable(box) then return box end
        if not secret(name) and type(name) == "string" then
            box = _G[name .. "EditBox"]
            if readable(box) then return box end
        end
    end

    local watching, installed, relink
    local function Changed()
        if not watching then return end
        if chat.observe then chat.observe() end
        if relink then relink() end
    end

    function chat.Watch()
        watching = chat.observe or relink
        if not watching then
            if chat.events then chat.events:UnregisterAllEvents() end
            return
        end
        if not chat.events then
            chat.events = CreateFrame("Frame")
            chat.events:SetScript("OnEvent", Changed)
        end
        pcall(chat.events.RegisterEvent, chat.events, "PLAYER_ENTERING_WORLD")
        local ok, result = pcall(chat.events.RegisterEvent, chat.events, "UPDATE_CHAT_WINDOWS")
        if not ok or result == false then pcall(chat.events.RegisterEvent, chat.events, "UPDATE_FLOATING_CHAT_WINDOWS") end
        if type(hooksecurefunc) == "function" then
            installed = installed or {}
            for _, name in ipairs({"FCF_OpenTemporaryWindow", "FCF_OpenNewWindow", "FCF_Close",
                                    "FCF_DockFrame", "FCF_UnDockFrame"}) do
                if not installed[name] and type(_G[name]) == "function" then
                    local success, done = pcall(hooksecurefunc, name, Changed)
                    if success and done ~= false then installed[name] = true end
                end
            end
        end
    end

    -- Linked windows share hooks and ownership with meters. Discover roles
    -- per root and pass candidates back before WindowParts changes any links.
    function chat.IsWindow(name)
        return type(name) == "string" and name:match("^ChatFrame%d+$") ~= nil
    end

    function chat.SetRelink(callback)
        if relink == callback then return end
        relink = callback
        chat.Watch()
    end

    function chat.NeedsRelink(region, Read)
        return relink and ((A.Client.isMainline and rawequal(region, QuickJoinToastButton))
            or (GeneralDockManager and rawequal(Read(region, "GetParent"), GeneralDockManager)))
    end

    local function ControlsEnabled(record, name)
        return record.fadeChatControls and not record.justHide and record.linkChatParts and chat.IsWindow(name)
    end

    function chat.SetRole(entry, kind)
        entry.input = kind == "input"
        entry.inherits = kind == chat.InheritedStrip
        entry.control = entry.input or entry.inherits or kind == "button"
    end

    function chat.ControlsHidden(group)
        return not (group.hovered or A.IsConfigPreviewActive())
    end

    function chat.ControlAlpha(region, entry, group, alpha, Read)
        -- Active input belongs to Blizzard. Never infer loss of focus from an
        -- unreadable value. An attached button strip already inherits the fade.
        if entry.input and Read(region, "HasFocus") ~= false then
            alpha = nil
        elseif group.controls and entry.control then
            if chat.ControlsHidden(group) then
                alpha = 0
            elseif entry.inherits then
                alpha = 1
            end
        end
        return alpha
    end

    function chat.LinkControls(group, record, name)
        group.controls = ControlsEnabled(record, name)
        if not group.controls then group.hovered = nil end
        return group.controls and group or nil
    end

    function chat.WatchInput(region, ensure, reapply)
        ensure(region, "gained", region.HookScript, "OnEditFocusGained", reapply)
        ensure(region, "lost", region.HookScript, "OnEditFocusLost", reapply)
    end

    function chat.Collect(root, name, windows, Include, Read)
        local controls = ControlsEnabled(Kong_Frames[root], name)
        local function Controls(window, key)
            Include(_G[key .. "Tab"])
            local strip = _G[key .. "ButtonFrame"]
            -- Only this verified direct child can bypass Independent. Its children
            -- (menu and channel) must still inherit through the strip exactly once.
            local attached = controls and rawequal(Read(strip, "GetParent"), window)
                and Read(strip, "IsIgnoringParentAlpha") ~= true
            Include(strip, attached and chat.InheritedStrip or "button")
            Include(chat.Input(window, key), "input")
        end
        Controls(root, name)
        if name ~= "ChatFrame1" then return end
        -- A managed tab must not also receive opacity through the dock.
        local dock = GeneralDockManager
        if readable(dock) then
            local shared = false
            for managed in pairs(Kong_Frames) do
                if rawequal(Read(managed, "GetParent"), dock) or (managed ~= root and windows[managed]
                    and chat.IsWindow(windows[managed])) then shared = true; break end
            end
            if not shared then Include(dock) end
        end
        -- Use the window's hover path without creating a frame record or group.
        -- An explicit user record always takes precedence in Include.
        if controls and A.Client.isMainline then Include(QuickJoinToastButton, "button") end
        Include(ChatFrameMenuButton, "button")
        Include(ChatFrameChannelButton, "button")
        Include(ChatFrameToggleVoiceMuteButton, "button")
        Include(ChatFrameToggleVoiceDeafenButton, "button")
        chat.Visit(function(window)
            if not readable(window) or window == root or Kong_Frames[window] then return end
            local docked, dock = window.isDocked, window.dock
            if secret(docked) or secret(dock) or not docked or (dock and dock ~= GeneralDockManager) then return end
            local key = Read(window, "GetName")
            if chat.IsWindow(key) then
                Include(window)
                Controls(window, key)
            end
        end)
    end
end

-- Chat
do
    -- Only the persisted condition IDs are part of the legacy profile contract.
    local _, A = ...
    local Conditions, chat = A.Conditions, A.ChatWindows
    local readable, secret = A.RegionAccess.CanRead, Conditions.IsSecretValue
    local recent, typing = {}, {}
    local lineHooks, inputHooks = setmetatable({}, {__mode="k"}), setmetatable({}, {__mode="k"})
    local lastLine, hasDelivery, focused, hasInput, waiting, timestamps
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
        if timestamps then
            for node in pairs(timestamps) do node:SetValue(now) end
        end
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

    -- Existing event expressions (including Seconds Since Event) require a
    -- timestamp. Reuse the same delivery hook and leave saved operands intact.
    Conditions:RegisterParameter("Chat Message Received", {
        version = 2, type = "Event", category = "Misc", isHidden = true, value = -math.huge,
        OnActivate = function(self)
            timestamps = timestamps or {}
            timestamps[self] = true
            Begin(recent, self)
        end,
        OnDeactivate = function(self)
            timestamps[self] = nil
            if not next(timestamps) then timestamps = nil end
            Finish(recent, self)
        end,
        Call = function()
            if not hasDelivery then return Conditions.PAUSED end
            return lastLine or -math.huge
        end,
    })

    Conditions:RegisterParameter("Message Received in Chat", {
        type = "Truth", category = "Misc", ParameterTypes = {"Number"},
        Init = function(self, create) self:SetParameter(1, create("User-Entered Number", 8)) end,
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
end
