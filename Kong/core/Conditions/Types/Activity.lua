-- Activity
do
    -- State predicates and event sources for the standard rule editor.
    local _, addon = ...
    local C = addon.Conditions
    local secret, paused = C.IsSecretValue, C.PAUSED

    -- Choices are regular child nodes. The first entry supplies the editor default.
    local function Choices(kind, names)
        for _, name in ipairs(names) do
            C:RegisterParameter(name, {type = kind, value = name})
        end
    end

    local function Valid(event)
        if not C_EventUtils or not C_EventUtils.IsEventValid then return true end
        local ok, valid = pcall(C_EventUtils.IsEventValid, event)
        return ok and not secret(valid) and valid == true
    end

    -- Registration can still be refused after validation. Pause the rule (also
    -- under Not) instead of inferring a negative state or starting a poll.
    local function Listening(node, event)
        local listeners = C.EventListeners[event]
        return listeners and listeners[node]
    end

    local function Membership(category, kind)
        local grouped, raid
        if category then
            grouped = IsInGroup(category)
            raid = IsInRaid(category)
        else
            grouped = IsInGroup()
            raid = IsInRaid()
        end
        if secret(grouped) or secret(raid) then return paused end
        if kind == "Raid Group" then return not not raid end
        if kind == "Party Group" then return grouped and not raid or false end
        return grouped or raid or false
    end

    Choices("Group Type", {"Any Group", "Party Group", "Raid Group"})
    C:RegisterParameter("In Group", {
        type = "Truth", category = "Unit", ParameterTypes = {"Group Type"},
        Events = {"GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD"},
        eventOnly = true, recheckOnSecretEvent = true,
        unavailableOnClient = not Valid("GROUP_ROSTER_UPDATE"),
        Call = function(self)
            if not IsInGroup or not IsInRaid or not Listening(self, "GROUP_ROSTER_UPDATE") then return paused end
            local kind = self.Parameters[1]:GetValue()
            local result = Membership(nil, kind)
            if result or not PARTY_CATEGORY_INSTANCE then return result end
            local ok, instance = pcall(Membership, PARTY_CATEGORY_INSTANCE, kind)
            return ok and instance or false
        end,
    })

    -- Each rule owns its timestamp. Event Occurred Recently handles the deadline.
    -- Changing the filter cannot carry the previous selection's window across.
    local selections = setmetatable({}, {__mode = "k"})
    local function SampleEvent(self)
        local events = self:SelectEvents()
        local supported = false
        for _, event in ipairs(events) do
            if Listening(self, event) then supported = true break end
        end
        if not supported then return paused end
        local option = self.Parameters[1] and self.Parameters[1].name
        if selections[self] ~= option then
            selections[self] = option
            return -math.huge
        end
        return self.value
    end

    local function AvailableEvents(events)
        local result = {}
        for _, event in ipairs(events) do
            if Valid(event) then result[#result + 1] = event end
        end
        return result
    end

    local function DefaultEvents(self) return self.Events end
    local function Stamp(self) self:SetValue(GetTime()) end
    local function Pulse(name, events, kind, handler, selectEvents, activate)
        local available = AvailableEvents(events)
        C:RegisterParameter(name, {
            type = "Event", category = "Misc", value = -math.huge,
            ParameterTypes = kind and {kind}, Events = available,
            unavailableOnClient = #available == 0,
            SelectEvents = selectEvents or DefaultEvents, Call = SampleEvent,
            handlesSecretEventArguments = true, OnActivate = activate, OnEvent = handler or Stamp,
        })
    end

    Choices("Unit Change", {"Skip Loss", "Include Loss"})
    local function UnitChanged(self, event)
        if self.Parameters[1]:GetValue() == "Skip Loss" then
            local unit = event == "PLAYER_TARGET_CHANGED" and "target" or "focus"
            local exists = C.ReadUnitExists(unit)
            if secret(exists) then return self:Pause() end
            if not exists then return end
        end
        Stamp(self)
    end
    Pulse("Target Changed", {"PLAYER_TARGET_CHANGED"}, "Unit Change", UnitChanged)
    -- Era's generated event list also mentions focus, but Kong has no Focus Unit there.
    Pulse("Focus Changed", C.Parameters["Focus Unit"] and {"PLAYER_FOCUS_CHANGED"} or {}, "Unit Change", UnitChanged)
    Pulse("Reputation Changed", {"CHAT_MSG_COMBAT_FACTION_CHANGE"})

    Choices("Zone Scope", {"Zone Only", "Include Subzones"})
    local locations = setmetatable({}, {__mode = "k"})
    local function ReadLocation(self, initial)
        local zone = GetRealZoneText and C.ReadOnce(GetRealZoneText, GetRealZoneText)
        local sub = GetSubZoneText and C.ReadOnce(GetSubZoneText, GetSubZoneText)
        -- Keep the last readable location across empty transition samples.
        -- A new subscription or a login must still seed its own baseline.
        if initial then locations[self] = nil end
        if secret(zone) or secret(sub) then
            locations[self] = nil
            return
        end
        if not zone or zone == "" then return end
        local old = locations[self]
        local changed = old and (zone ~= old.zone or
            (sub ~= old.sub and self.Parameters[1]:GetValue() == "Include Subzones"))
        local current = old or {}
        current.zone, current.sub = zone, sub
        locations[self] = current
        if not initial and changed then Stamp(self) end
    end
    local function ZoneEvent(self, event, login, reload)
        local initial = event == "PLAYER_ENTERING_WORLD" and
            (secret(login) or secret(reload) or login or reload)
        ReadLocation(self, initial)
    end
    local zoneEvents = {"ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS"}
    if #AvailableEvents(zoneEvents) > 0 then zoneEvents[#zoneEvents + 1] = "PLAYER_ENTERING_WORLD" end
    Pulse("Zone Changed", zoneEvents, "Zone Scope", ZoneEvent, nil, function(self) ReadLocation(self, true) end)

    -- Incoming messages are independent of chat window filters. Select only the
    -- requested event names, so neither the sender nor the message is needed.
    -- Persist the original Social Chat and Guild Chat keys. New rules start
    -- with All. Select channel events without reading protected payloads.
    do
        local channels = {
            ["Whispers"] = {"CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER"},
            ["Say or Yell"] = {"CHAT_MSG_SAY", "CHAT_MSG_YELL"},
            ["Party or Raid"] = {"CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
                "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER"},
            ["Guild Chat"] = {"CHAT_MSG_GUILD", "CHAT_MSG_OFFICER"},
            ["Channels"] = {"CHAT_MSG_CHANNEL"},
        }
        local names = {"All Chat", "Social Chat", "Whispers", "Say or Yell", "Party or Raid", "Guild Chat", "Channels"}
        Choices("Chat Channel", names)
        local all, social = {}, {}
        channels["All Chat"], channels["Social Chat"] = all, social
        for i = 3, #names do
            local name = names[i]
            local list = AvailableEvents(channels[name])
            channels[name] = list
            for _, event in ipairs(list) do
                all[#all + 1] = event
                if name ~= "Channels" then social[#social + 1] = event end
            end
        end
        for name, list in pairs(channels) do C.Parameters[name].unavailableOnClient = #list == 0 end
        local function ChannelEvents(self)
            return channels[self.Parameters[1]:GetValue()] or self.Events
        end
        Pulse("Chat Activity", all, "Chat Channel", Stamp, ChannelEvents)
    end

    -- Blizzard indexes eleven inventory alerts independently of equipment slot IDs.
    -- The durability frame may itself be hidden while a broken item is equipped.
    Choices("Durability Alert", {"Broken", "Damaged or Broken"})
    C:RegisterParameter("Equipment Damaged", {
        type = "Truth", category = "Misc", ParameterTypes = {"Durability Alert"},
        Events = AvailableEvents({"UPDATE_INVENTORY_ALERTS", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD"}),
        unavailableOnClient = not Valid("UPDATE_INVENTORY_ALERTS"),
        eventOnly = true, recheckOnSecretEvent = true,
        Call = function(self)
            if not GetInventoryAlertStatus or not Listening(self, "UPDATE_INVENTORY_ALERTS") then return paused end
            local warning = self.Parameters[1]:GetValue() == "Damaged or Broken"
            for index = 1, 11 do
                local status = GetInventoryAlertStatus(index)
                if secret(status) then return paused end
                if status == 2 or (warning and status == 1) then return true end
            end
            return false
        end,
    })

    -- Retail refreshes its Honor XP bar on this unit event. For Era and Forever
    -- use the combat notification, independent of the client's XP bar support.
    local function HonorEvent(self, event, unit)
        if event == "HONOR_XP_UPDATE" and (secret(unit) or unit ~= "player") then return end
        Stamp(self)
    end
    local honor = addon.Client.isRetail and Valid("HONOR_XP_UPDATE") and "HONOR_XP_UPDATE"
        or "CHAT_MSG_COMBAT_HONOR_GAIN"
    Pulse("Honor Update", {honor}, nil, HonorEvent)
end

-- Status Bar
do
    -- Watch requested bar values rather than animated fill positions.
    local _, A = ...
    local C = A.Conditions
    local secret = C.IsSecretValue
    local states, selected = {}, {}
    local hooked = setmetatable({}, {__mode="k"})

    local function Hook(object, method, callback)
        if hooked[object] then return true end
        if type(object[method]) ~= "function" or not hooksecurefunc then return false end
        local ok, result = pcall(hooksecurefunc, object, method, callback)
        if ok and not secret(result) and result ~= false then hooked[object] = true; return true end
    end

    local function Notify(state)
        if A.loadingWorld then return end
        local nodes = {}
        for node in pairs(state.nodes) do nodes[#nodes+1] = node end
        for _, node in ipairs(nodes) do
            if selected[node] == state then node:SetValue(GetTime()) end
        end
    end

    local function Values(state, value, low, high, level, cap, initial)
        if secret(value) or secret(low) or secret(high) or secret(level) or secret(cap)
            or type(value) ~= "number" or type(low) ~= "number" or type(high) ~= "number" then return end
        local changed = state.value ~= nil and (state.value ~= value or state.low ~= low or state.high ~= high
            or state.level ~= nil and level ~= nil and state.level ~= level
            or state.cap ~= nil and cap ~= nil and state.cap ~= cap)
        state.value, state.low, state.high, state.level, state.cap = value, low, high, level, cap
        if changed and not initial then Notify(state) end
    end

    local function OnValues(bar, value, low, high, level, cap)
        if secret(bar) then return end
        for container, state in pairs(states) do
            if state.bar == bar then
                local shown = container:GetShownBar()
                if not secret(shown) and shown == bar then Values(state, value, low, high, level, cap) end
            end
        end
    end

    local function Seed(state, fill)
        local low, high = fill:GetMinMaxValues()
        local level = fill.level
        if state.bar.supportsAnimation and fill.GetTargetValue then
            if secret(fill.pendingMin) or secret(fill.pendingMax) or secret(fill.pendingLevel) then return end
            low, high = fill.pendingMin or low, fill.pendingMax or high
            level = fill.pendingLevel or level
            Values(state, fill:GetTargetValue(), low, high, level, nil, true)
        else
            Values(state, fill:GetValue(), low, high, level, nil, true)
        end
    end

    -- ApplyPendingBarToShow updates the new bar before publishing its index.
    -- Read it after that method returns, including deferred animation completions.
    local function Shown(container)
        local state = states[container]
        if not state then return end
        local bar = container:GetShownBar()
        if secret(bar) or not bar then state.bar = nil; return end
        if state.bar == bar then return end
        local changed = state.previous and state.previous ~= bar
        state.previous, state.bar, state.value = bar, bar, nil
        if not Hook(bar, "SetBarValues", OnValues) then state.bar = nil; return end
        if bar.StatusBar then pcall(Seed, state, bar.StatusBar) end
        if changed then Notify(state) end
    end

    local function Detach(node)
        local state = selected[node]
        if not state then return end
        selected[node], state.nodes[node] = nil, nil
        if not next(state.nodes) then states[state.container] = nil end
    end

    local function Sample(node)
        local container = _G[node.Parameters[1].name .. "StatusTrackingBarContainer"]
        local state = selected[node]
        if state and state.container == container then return node.value end
        Detach(node)
        if not container or type(container.GetShownBar) ~= "function"
            or not Hook(container, "ApplyPendingBarToShow", Shown) then return C.PAUSED end
        state = states[container]
        if not state then
            state = {container=container, nodes={}}
            states[container] = state
            Shown(container)
        end
        state.nodes[node], selected[node] = true, state
        return -math.huge
    end

    for _, name in ipairs({"Main", "Secondary"}) do
        C:RegisterParameter(name, {type="Status Bar", value=name})
    end
    C:RegisterParameter("Status Bar Changed", {
        type="Event", category="Misc", value=-math.huge, ParameterTypes={"Status Bar"},
        Events={"PLAYER_ENTERING_WORLD"}, Call=Sample, OnDeactivate=Detach,
        OnEvent=function(node)
            Detach(node)
            node:SetValue()
        end,
    })
end
