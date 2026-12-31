-- Editor hints only. Loading an addon does not identify the last alpha writer.
local _, UI = ...
local api = UI.Model.api
local secret = api.Conditions.IsSecretValue
local hints = {}
UI.Compatibility = hints

local chat = {
    main = "Chattynator replaces the Blizzard chat display. Configure chat fading in Chattynator.",
    input = "Chattynator reuses this input and adjusts its opacity with the main chat window.",
    window = "Chattynator controls chat opacity. Configure fading there. Additional window numbers can change when a window closes.",
    host = "This is Chattynator's link handler. Its chat windows ignore the handler's opacity.",
    lines = "Kong may miss lines displayed by Chattynator. For whispers, group or guild messages, use Chat Activity.",
}

-- Retry incomplete loads on the next relevant request. Never load the addon.
local loaded
local function ChatLoaded()
    if loaded then return true end
    if not C_AddOns or type(C_AddOns.IsAddOnLoaded) ~= "function" then return false end
    local ok, _, ready = pcall(C_AddOns.IsAddOnLoaded, "Chattynator")
    loaded = ok and not secret(ready) and ready == true
    return loaded
end

function hints.ConditionHelp(name, help)
    if name == "Message Received in Chat" and ChatLoaded() then return help .. "\n\n" .. chat.lines end
    return help
end

-- A path is only a cheap filter. Require the actual host and a live, numbered
-- direct child, never a similarly named frame or a released pool object.
local function Window(region, host)
    local id = region:GetID()
    local parent = region:GetParent()
    return not secret(id) and type(id) == "number" and id > 0
        and not secret(parent) and rawequal(parent, host)
end

local client = UI.Model.lib.Client
local nativePath = client.isForever and "ObjectiveTrackerFrame" or client.isClassicEra and "QuestWatchFrame"
local trackerPath = "Questie_BaseFrame"

-- AceDB can initialize sections on access. Only inspect already materialized
-- fields, and re-read the current profile after toggles or profile changes.
local function Field(object, key)
    if secret(object) or type(object) ~= "table" then return nil end
    local value = rawget(object, key)
    if not secret(value) then return value end
end

local function ReadTracker()
    local _, loaded = C_AddOns.IsAddOnLoaded("Questie")
    if secret(loaded) or loaded ~= true or Field(Questie, "started") ~= true then return end
    local profile = Field(Field(Questie, "db"), "profile")
    local frame = _G[trackerPath]
    if Field(profile, "trackerEnabled") == true and api.CanReadRegion(frame)
        and api.IsFrameRegion(frame) then return frame, profile end
end

local function Tracker()
    if not nativePath or not C_AddOns or type(C_AddOns.IsAddOnLoaded) ~= "function" then return end
    local ok, frame, profile = pcall(ReadTracker)
    if ok then return frame, profile end
end

local function StillActive(item)
    local frame = Tracker()
    return rawequal(frame, item.region)
end

-- Match the existing catalog aliases without changing the catalog or preset targets.
function hints.CollectTracker(query, emit)
    if not nativePath or query.suggestions then return end
    local catalog = UI.FrameCatalog
    local role = catalog.Find(nativePath)
    if not role then return end
    local rank = catalog.Match(role, query) or catalog.Rank("questtrackerquestie", query)
        or catalog.Rank("questiebaseframe", query)
    if not rank then return end
    local frame = Tracker()
    if frame then
        emit(query, frame, trackerPath, role.name, "Questie", role, rank, StillActive)
        return nativePath
    end
end

local function TrackerNotice(region)
    if not nativePath then return end
    local native, base, doll = _G[nativePath], _G[trackerPath], _G.DurabilityFrame
    local standard = not secret(native) and rawequal(region, native)
    local durability = not secret(doll) and rawequal(region, doll)
    if not standard and not durability and (secret(base) or not rawequal(region, base)) then return end
    local frame, profile = Tracker()
    if not frame or not api.CanReadRegion(region) then return end
    if standard then
        return "Questie replaces this tracker. Add Questie_BaseFrame and choose Use Frame Preset... in its settings."
    elseif durability then
        if Field(profile, "stickyDurabilityFrame") == true then
            return "Questie moves and shows or hides this indicator. Turn off Sticky Durability Frame in Questie to manage it separately."
        end
        return
    end
    local note = "Questie tracker."
    if Field(profile, "trackerFadeTracker") == true then note = note .. " Turn off Fade Tracker in Questie to let Kong control opacity." end
    if Field(profile, "hideTrackerInCombat") == true then note = note .. " Questie hides it in combat." end
    if Field(profile, "hideTrackerInInstances") == true then note = note .. " Questie hides it in instances." end
    return note
end

function hints.FrameNotice(region, framePath)
    if secret(region) or not region then return end
    local notice
    if not secret(ChatFrame1) and rawequal(region, ChatFrame1) then notice = chat.main
    elseif not secret(ChatFrame1EditBox) and rawequal(region, ChatFrame1EditBox) then notice = chat.input
    elseif not secret(framePath) and type(framePath) == "string" and framePath:find("ChattynatorHyperlinkHandler", 1, true) then
        local host = _G.ChattynatorHyperlinkHandler
        if not api.CanReadRegion(host) or not api.CanReadRegion(region) then return end
        if rawequal(region, host) then notice = chat.host
        else
            local ok, active = pcall(Window, region, host)
            if ok and active then notice = chat.window end
        end
    end
    if not notice then return TrackerNotice(region) end
    if ChatLoaded() and api.CanReadRegion(region) then return notice end
end

function hints.FrameHelp(region, framePath, help)
    local notice = hints.FrameNotice(region, framePath)
    return notice and (help .. "\n\n" .. notice) or help
end
