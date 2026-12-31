-- Track quest snapshots and turn-ins for progress conditions.
local _, addon = ...
local Conditions = addon.Conditions
local api = C_QuestLog or {}
local clients, snapshots, turnIns = {}, {}, {}
local TURN_IN_DEDUP_WINDOW = 0.2
local logKnown = false
local watcher = {eventOnly = true, handlesSecretEventArguments = true}
local events = {
    "QUEST_LOG_UPDATE", "QUEST_WATCH_UPDATE", "QUEST_ACCEPTED",
    "QUEST_REMOVED", "QUEST_TURNED_IN", "PLAYER_ENTERING_WORLD",
}
local progressPercent = api.GetQuestProgressBarPercent or GetQuestProgressBarPercent
local getCount = api.GetNumQuestLogEntries or GetNumQuestLogEntries
local supported = addon.Client.capabilities.questObjectives
    and addon.Client.capabilities.timers and type(getCount) == "function"
    and (type(api.GetInfo) == "function" or type(GetQuestLogTitle) == "function")

local function Public(value, kind)
    return not Conditions.IsSecretValue(value) and type(value) == kind
end

local function Count(value)
    return Public(value, "number") and value >= 0 and value < math.huge and value == math.floor(value)
end

local Activity = {
    name = "Quest Activity",
    triggers = {
        {key = "progress", label = "Quest Progress", snapshot = true},
        {key = "objective", label = "Objective Completed", snapshot = true},
        {key = "accept", label = "Quest Accepted"},
        {key = "turnin", label = "Quest Turned In"},
        {key = "ready", label = "Quest Ready to Turn In", snapshot = true},
    },
}
addon.QuestActivity = Activity
local defaultTriggers = supported and {progress = true} or {accept = true}
local lastActivity = setmetatable({}, {__mode = "k"})
local function Options(node)
    local options = node.questActivity
    return Public(options, "table") and options or defaultTriggers
end
Activity.Options = Options

function Activity.Available(trigger)
    return not trigger.snapshot or supported
end

local function Enabled(options, key)
    local value = options[key]
    return Public(value, "boolean") and value
end
Activity.Enabled = Enabled

local function WatchesSnapshots(node)
    if node.questKind ~= "activity" then return node.questKind ~= "turnin" end
    local options = Options(node)
    return supported and (Enabled(options, "progress") or Enabled(options, "objective") or Enabled(options, "ready"))
end

local function QuestID(self)
    local value = self:GetParameter(1):GetValue()
    if not Public(value, "number") or value < 0 or value == math.huge
        or value ~= math.floor(value) then return nil end
    return value
end

local function Entry(index)
    if api.GetInfo then
        local ok, info = pcall(api.GetInfo, index)
        if not ok or not Public(info, "table") then return nil end
        if not Public(info.isHeader, "boolean") then return nil end
        if info.isHeader then return false end
        if Public(info.questID, "number") then return info.questID end
    else
        local ok, _, _, _, header, _, complete, _, id = pcall(GetQuestLogTitle, index)
        if not ok or Conditions.IsSecretValue(header) then return nil end
        if header then return false end
        if not Public(id, "number") then return nil end
        if Conditions.IsSecretValue(complete) then return id end
        -- Only a readable legacy log entry uses nil for an unfinished quest.
        if complete == nil then return id, false end
        return id, complete
    end
end

local function ReadObjective(id, objective, previous)
    if not Public(objective, "table") or not Public(objective.finished, "boolean")
        or not Public(objective.type, "string") or not Public(objective.text, "string")
        or not Public(objective.numFulfilled, "number")
        or not Public(objective.numRequired, "number") then return end
    local count, required = objective.numFulfilled, objective.numRequired
    if objective.type == "progressbar" and progressPercent then
        local success, percent = pcall(progressPercent, id)
        if not success or not Public(percent, "number") then return end
        count, required = percent, 100
    end
    if count ~= count or required ~= required then return end
    -- Compare only validated scalar values. Progress bars still sample
    -- their separate percentage API even when the displayed text is static.
    if previous and previous.text == objective.text and previous.objectiveType == objective.type
        and previous.required == required and previous.count == count
        and previous.finished == objective.finished then return previous end
    -- Blizzard identifies tracker lines by index. Text helps match the same
    -- objective when a sequential quest inserts or reorders its lines.
    local label = objective.text:gsub("%d[%d%.,]*%s*/%s*%d[%d%.,]*", "#/#")
        :gsub("%d[%d%.,]*%s*%%", "#%%")
    local kind = objective.type .. "\031" .. tostring(required)
    return {kind = kind, label = label, key = kind .. "\031" .. label, count = count,
        finished = objective.finished, text = objective.text, objectiveType = objective.type, required = required}
end

local function Snapshot(id, legacyComplete)
    local ok, objectives = pcall(api.GetQuestObjectives, id)
    if not ok or not Public(objectives, "table") then return nil end
    local previous = snapshots[id]
    local old = previous and previous.objectives
    local changed, lines = nil, 0
    if not old then changed = {} end
    for index, raw in ipairs(objectives) do
        lines = index
        local prior = old and old[index]
        local objective = ReadObjective(id, raw, prior)
        if not changed and objective ~= prior then
            changed = {}
            for i = 1, index - 1 do changed[i] = old[i] end
        end
        if changed then changed[index] = objective end
    end

    local complete
    if api.IsComplete then
        local success, value = pcall(api.IsComplete, id)
        if success and Public(value, "boolean") then complete = value end
    elseif Public(legacyComplete, "number") then
        complete = legacyComplete > 0
    elseif Public(legacyComplete, "boolean") then
        complete = legacyComplete
    end

    -- Keep previous snapshots immutable until progress has been compared.
    -- Track line count separately because an unreadable row leaves a hole.
    if not changed and previous.lines == lines then
        if previous.complete == complete then return previous end
        return {objectives = old, keys = previous.keys, lines = lines, complete = complete}
    end
    if not changed then
        changed = {}
        for i = 1, lines do changed[i] = old[i] end
    end
    local keys = {}
    for _, objective in pairs(changed) do
        local key = objective.key
        if keys[key] == nil then keys[key] = objective
        else keys[key] = false end
    end
    return {objectives = changed, keys = keys, lines = lines, complete = complete}
end

local function Emit(kind)
    local stamp = GetTime()
    for condition in pairs(clients) do
        if condition.questKind == kind then condition:SetValue(stamp)
        elseif condition.questKind == "activity" and Enabled(Options(condition), kind) then
            lastActivity[condition] = stamp
            condition:SetValue()
        end
    end
end

local function WithoutCount(objective)
    return (objective.label:gsub("%f[%w]%d+%f[%W]", function(number)
        if tonumber(number) == objective.count then return "#" end
    end))
end

local function Compare(before, after)
    local progress, completion = false, false
    for index, objective in pairs(after.objectives) do
        local previous = after.keys[objective.key] and before.keys[objective.key]
        if not previous and after.keys[objective.key] == objective and before.keys[objective.key] == nil then
            local oldLine = before.objectives[index]
            if oldLine and oldLine.kind == objective.kind
                and before.keys[oldLine.key] == oldLine and after.keys[oldLine.key] == nil
                and ((not oldLine.finished and objective.finished) or WithoutCount(oldLine) == WithoutCount(objective)) then
                -- Localized counters and completion text can change a line's label.
                previous = oldLine
            end
        end
        if previous then
            if objective.count > previous.count then progress = true end
            if not previous.finished and objective.finished then
                progress, completion = true, true
            end
        end
    end
    return progress, completion
end

local function NotifyStates()
    for condition in pairs(clients) do
        if condition.questKind == "complete" or (condition.questKind == "activity"
            and Enabled(Options(condition), "ready")) then condition:SetValue() end
    end
end

local scanning = false
local knownIDs = {}

local function NeedsSnapshots()
    for condition in pairs(clients) do
        if WatchesSnapshots(condition) then return true end
    end
    return false
end

local function AddWatchedIDs(requested)
    if type(api.GetNumQuestWatches) ~= "function" or type(api.GetQuestIDForQuestWatchIndex) ~= "function" then return end
    local ok, count = pcall(api.GetNumQuestWatches)
    if not ok or not Count(count) then return end
    for index = 1, count do
        local read, id = pcall(api.GetQuestIDForQuestWatchIndex, index)
        if read and Count(id) and id > 0 then requested[id] = true end
    end
end

local function Scan(baseline)
    if scanning or not NeedsSnapshots() then return end
    scanning = true
    local fresh, known = {}, true
    local success = pcall(function()
        local count, total = getCount()
        assert(Count(count))
        local function Collect(index)
            local id, complete = Entry(index)
            if id == nil then known = false
            elseif Count(id) and id > 0 then
                knownIDs[id] = true
                if fresh[id] == nil then fresh[id] = Snapshot(id, complete) or false end
            end
        end
        for index = 1, count do Collect(index) end
        local requested = {}
        for id in pairs(knownIDs) do
            -- A false snapshot was already attempted during this scan.
            if fresh[id] == nil then requested[id] = true end
        end
        AddWatchedIDs(requested)
        for condition in pairs(clients) do
            local id = condition.questKind == "complete" and QuestID(condition)
            if id and id > 0 then requested[id] = true end
        end
        for id in pairs(requested) do
            if fresh[id] == nil and type(api.IsOnQuest) == "function" then
                local ok, active = pcall(api.IsOnQuest, id)
                if not ok or not Public(active, "boolean") then known = false
                elseif active then
                    knownIDs[id] = true
                    fresh[id] = Snapshot(id) or false
                else knownIDs[id] = nil end
            elseif fresh[id] == nil and knownIDs[id] then
                fresh[id] = Snapshot(id) or false
            end
        end
        local found = 0
        for _ in pairs(fresh) do found = found + 1 end
        known = known and Count(total) and found == total
    end)
    scanning = false
    local previous = snapshots
    snapshots, logKnown = fresh, success and known
    if not baseline then
        local progress, objective = false, false
        for id, current in pairs(fresh) do
            local before = previous[id]
            if current and before and current.objectives ~= before.objectives then
                local advanced, completed = Compare(before, current)
                progress, objective = progress or advanced, objective or completed
                if progress and objective then break end
            end
        end
        if progress then Emit("progress") end
        if objective then Emit("objective") end
    end
    NotifyStates()
end

local function RefreshSnapshots()
    Scan(false)
end

function watcher:OnEvent(event, first, second)
    if scanning then return end
    if event == "PLAYER_ENTERING_WORLD" then
        snapshots, turnIns, logKnown = {}, {}, false
        if type(api.IsOnQuest) ~= "function" then knownIDs = {} end
    elseif event == "QUEST_ACCEPTED" then
        -- Current clients pass questID; older clients pass logIndex, questID.
        local id = Public(second, "number") and second or first
        if Count(id) and id > 0 then
            snapshots[id], turnIns[id], knownIDs[id] = nil, nil, true
        end
        Emit("accept")
    elseif event == "QUEST_WATCH_UPDATE" and Count(first) and first > 0 then
        knownIDs[first] = true
    elseif event == "QUEST_REMOVED" then
        if Public(first, "number") then snapshots[first], knownIDs[first] = nil, nil end
    elseif event == "QUEST_TURNED_IN" and Public(first, "number") then
        local now = GetTime()
        for id, stamp in pairs(turnIns) do
            if now - stamp > TURN_IN_DEDUP_WINDOW then turnIns[id] = nil end
        end
        if not turnIns[first] then
            turnIns[first] = now
            Emit("turnin")
        end
        snapshots[first], knownIDs[first] = nil, nil
    end
    if NeedsSnapshots() then Conditions:Schedule(watcher, 0.2, RefreshSnapshots, true) end
end

function watcher:Pause()
    snapshots, logKnown = {}, false
    NotifyStates()
end

local function Activate(self)
    if self.questKind == "activity" then
        local options, any = Options(self)
        for _, trigger in ipairs(Activity.triggers) do
            if Activity.Available(trigger) and Enabled(options, trigger.key) then any = true; break end
        end
        if not any then return end
    end
    local first = not next(clients)
    local hadSnapshots = NeedsSnapshots()
    clients[self] = true
    if first then
        for _, event in ipairs(events) do Conditions:RegisterEvent(event, watcher) end
    end
    -- Joining an existing observer must leave its pending comparison intact.
    if not hadSnapshots and WatchesSnapshots(self) then Scan(true) end
end

local function Deactivate(self)
    lastActivity[self] = nil
    if not clients[self] then return end
    clients[self] = nil
    if not NeedsSnapshots() then
        Conditions:CancelScheduled(watcher)
        snapshots, logKnown = {}, false
        if type(api.IsOnQuest) ~= "function" then knownIDs = {} end
    end
    if next(clients) then return end
    for _, event in ipairs(events) do Conditions:UnregisterEvent(event, watcher) end
    turnIns = {}
end

local function ReadyToTurnIn()
    local unknown = not logKnown
    for _, quest in pairs(snapshots) do
        if not quest or quest.complete == nil then unknown = true
        elseif quest.complete then return true end
    end
    if unknown then return Conditions.PAUSED end
    return false
end

local function ActivityDuration(node)
    local value = node:GetParameter(1):GetValue()
    if Public(value, "number") and value >= 0 and value < math.huge then return value end
end

Conditions:RegisterParameter(Activity.name, {
    type = "Truth", category = "Quest", questKind = "activity",
    ParameterTypes = {"Number"}, unavailable = not addon.Client.capabilities.timers,
    Init = function(self, create)
        self:SetParameter(1, create("User-Entered Number", 5))
        self.questActivity = {}
        for key, value in pairs(defaultTriggers) do self.questActivity[key] = value end
    end,
    OnActivate = Activate, OnDeactivate = Deactivate,
    IsValid = function(self)
        local options = self.questActivity
        if Conditions.IsSecretValue(options) or (options ~= nil and type(options) ~= "table") then
            return false, "Invalid quest triggers"
        end
        for _, trigger in ipairs(Activity.triggers) do
            local value = Options(self)[trigger.key]
            if Conditions.IsSecretValue(value) or (value ~= nil and type(value) ~= "boolean") then
                return false, "Invalid quest trigger: " .. trigger.label
            end
        end
        return ActivityDuration(self) ~= nil, "Enter a nonnegative quest event duration"
    end,
    Call = function(self)
        local stamp = lastActivity[self]
        if stamp then
            local duration = ActivityDuration(self)
            if duration and addon.EventWithin(self, stamp, duration) then return true end
        end
        if Enabled(Options(self), "ready") then return ReadyToTurnIn() end
        return false
    end,
})

for _, definition in ipairs({
    {"Quest Progress Changed", "progress"},
    {"Quest Objective Completed", "objective"},
    {"Quest Turned In", "turnin"},
}) do
    Conditions:RegisterParameter(definition[1], {
        type = "Event", category = "Quest", questKind = definition[2],
        isHidden = true,
        ParameterTypes = {}, unavailable = not supported, value = -math.huge,
        OnActivate = Activate, OnDeactivate = Deactivate,
    })
end

Conditions:RegisterParameter("Quest Is Complete", {
    type = "Truth", category = "Quest", questKind = "complete",
    isHidden = true,
    ParameterTypes = {"Number"}, unavailable = not supported,
    OnActivate = Activate, OnDeactivate = Deactivate,
    IsValid = function(self)
        return QuestID(self) ~= nil, "Quest ID must be a nonnegative integer (0 = any)"
    end,
    Call = function(self)
        local wanted = QuestID(self)
        if not wanted then return Conditions.PAUSED end
        if wanted > 0 then
            local quest = snapshots[wanted]
            if quest == nil then
                if type(api.IsOnQuest) == "function" then
                    local ok, active = pcall(api.IsOnQuest, wanted)
                    if ok and Public(active, "boolean") and not active then return false end
                elseif logKnown then return false end
                return Conditions.PAUSED
            end
            if not quest or quest.complete == nil then return Conditions.PAUSED end
            return quest.complete
        end
        return ReadyToTurnIn()
    end,
})
