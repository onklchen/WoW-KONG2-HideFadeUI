-- Compatibility
do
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

    -- Only Add Preset targets the replaced Blizzard window. Keep portable
    -- recipes, existing drafts, search and saved profiles available.
    function hints.HidePreset(path)
        return path == "ChatFrame1" and ChatLoaded()
    end

    -- One warning marker per choice. Keep each reason and its own remedy.
    -- Bar registries are shared by all rows in the current menu.
    function hints.PresetAdvice(item, notices)
        if hints.HidePreset(item.path) then return "hidden" end
        local members = item.set and item.set.members
        local provider = notices and UI.SearchProviders.PresetNotice(notices, item.path, members)
        local warning = hints.FrameNotice(item.region, item.path)
        if members then
            for i, member in ipairs(members) do
                local note = hints.FrameNotice(item.targets[i], member.path)
                if note then warning = warning and warning .. "\n\n" .. note or note end
            end
        end
        if item.conflict then
            warning = (warning and warning .. "\n\n" or "") .. "Visibility may overlap with " .. item.conflict .. "."
        end
        if provider then
            warning = (warning and warning .. "\n\n" or "") .. "Active bars from " .. provider .. ". This preset still uses Blizzard frames."
                .. " For an addon bar, use Frame Search, then choose Use Frame Preset... in its settings."
                .. "\n\nDisable fading for that bar in the addon or enable Override Alpha Control in Kong."
        end
        if warning then return "warning", warning end
        return "normal"
    end

    function hints.FrameHelp(region, framePath, help)
        local notice = hints.FrameNotice(region, framePath)
        return notice and (help .. "\n\n" .. notice) or help
    end
end

-- Bars
do
    -- Read bar registries on search or when Add Preset opens. Never load an addon, modify a
    -- foreign object or turn a display label into a persistence path.
    local _, UI = ...
    local M, C = UI.Model, UI.FrameCatalog
    local secret, CanRead = M.lib.IsSecretValue, M.api.CanReadRegion
    local S = {}
    UI.SearchProviders = S

    local function Loaded(name)
        if not C_AddOns or type(C_AddOns.IsAddOnLoaded) ~= "function" then return false end
        -- The first API result also includes addons still being loaded.
        local ok, _, loaded = pcall(C_AddOns.IsAddOnLoaded, name)
        return ok and not secret(loaded) and loaded == true
    end

    local function PublicTable(value)
        return not secret(value) and type(value) == "table"
    end

    local function Off(value)
        return not secret(value) and (value == nil or value == false)
    end

    -- The two registers have different lifetimes: BT4 retains disabled bars;
    -- Dominos removes freed bars but retains their global frames for reuse.
    local function Enabled(bar, bartender)
        if bartender then
            local config = bar.config
            if not PublicTable(config) or secret(config.enabled) or config.enabled ~= true or not Off(bar.disabled) then return false end
            local visibility = config.visibility
            if not PublicTable(visibility) or secret(visibility.custom) then return false end
            -- Custom conditions replace the Always Hide checkbox.
            return visibility.custom == true or Off(visibility.always)
        end
        local settings = bar.sets
        return PublicTable(settings) and Off(settings.hidden)
    end

    local function ActivePath(id, bar, bartender)
        if secret(id) or (type(id) ~= "string" and type(id) ~= "number") or not CanRead(bar) then return end
        if not Enabled(bar, bartender) then return end
        local path = (bartender and "BT4Bar" or "DominosFrame") .. tostring(id)
        local global = _G[path]
        if secret(global) or not rawequal(global, bar) then return end
        local name = bar:GetName()
        if not secret(name) and name == path then return path end
    end

    local function DisplayName(bar, bartender)
        local label
        if bartender then label = bar.name
        else label = bar:GetDisplayName() end
        if not secret(label) and type(label) == "string" and label ~= "" then return label end
        -- A missing label stays available through ordinary raw-path search.
    end

    -- Only allocate this narrow search-alias map for a loaded BT4 on modern clients.
    -- IDs are the fixed binding IDs, not the displayed bar numbers.
    local function BartenderRoles()
        if not M.lib.Client.isMainline then return end
        return {
            ["1"] = "MainActionBar", ["6"] = "MultiBarBottomLeft", ["5"] = "MultiBarBottomRight",
            ["3"] = "MultiBarRight", ["4"] = "MultiBarLeft", ["13"] = "MultiBar5",
            ["14"] = "MultiBar6", ["15"] = "MultiBar7",
            PetBar = "PetActionBar", StanceBar = "StanceBar", BagBar = "BagsBar", MicroMenu = "MicroMenu",
            QueueStatus = "QueueStatusButton", Vehicle = "MainMenuBarVehicleLeaveButton",
            Status = "StatusTrackingBarManager", TotemBar = "MultiCastActionBarFrame",
        }
    end

    local function Best(rank, other)
        if other and (not rank or other < rank) then return other end
        return rank
    end

    local function Match(query, name, addon, path, role)
        local rank = Best(C.Rank(C.Fold(name), query), C.Rank(C.Fold(name .. " " .. addon), query))
        if role then rank = Best(rank, C.Match(role, query)) end
        -- Raw names remain searchable, but "bar 2" must not also match the internal
        -- BT4Bar2 (Bonus Action Bar). An explicit provider prefix identifies a raw path.
        if query.key:find("bt4", 1, true) or query.key:find("dominosframe", 1, true) then
            rank = Best(rank, C.Rank(C.Fold(path), query))
        end
        return rank
    end

    local function VisitBar(id, bar, bartender, visit)
        local path = ActivePath(id, bar, bartender)
        if not path then return end
        return visit(id, bar, path)
    end

    -- Registry methods return an iterator, not a copied list. The total is bounded
    -- (Dominos permits up to 168 numbered bars plus its auxiliary bars). Guard each
    -- entry independently so a restricted object cannot suppress the other bars.
    local function VisitRegistry(addon, visit)
        local bartender = addon == "Bartender4"
        local provider = _G[addon]
        if not PublicTable(provider) then return end
        local registry = bartender and provider.Bar or not bartender and provider.Frame
        if not PublicTable(registry) then return end
        local visited = 0
        for id, bar in registry:GetAll() do
            visited = visited + 1
            if visited > 256 then break end
            local ok, stop = pcall(VisitBar, id, bar, bartender, visit)
            if ok and stop then return true end
        end
    end

    -- Only mark areas backed by an active registry entry. An area warning never
    -- supplies a search alias, a binding ID or a target for selection.
    local function Areas(bartender)
        if bartender then
            return {PetBar = "PetActionBar", StanceBar = "StanceBar", BagBar = "BagsBar", MicroMenu = "MicroMenu",
                QueueStatus = "QueueStatusButton", Vehicle = "MainMenuBarVehicleLeaveButton",
                Status = "progress", TotemBar = "MultiCastActionBarFrame", ExtraActionBar = "extra"}
        end
        return {pet = "PetActionBar", class = "StanceBar", bags = "BagsBar", menu = "MicroMenu",
            queue = "QueueStatusButton", possess = "MainMenuBarVehicleLeaveButton", extra = "extra",
            exp = "progress", artifact = "progress", encounter = "PlayerPowerBarAlt",
            cast = "cast", mirror = "mirror", talk = "TalkingHeadFrame",
            totem = "MultiCastActionBarFrame", totem2 = "MultiCastActionBarFrame", totem3 = "MultiCastActionBarFrame"}
    end

    local function CollectAddon(addon, query, emit, notices)
        if not Loaded(addon) then return notices end
        local bartender = addon == "Bartender4"
        local roles = bartender and query and not query.suggestions and BartenderRoles()
        local areas = Areas(bartender)
        pcall(VisitRegistry, addon, function(id, bar, path)
            notices = notices or {}
            local area = tonumber(id) and "actions" or areas[id]
            if area then
                local prior = notices[area]
                notices[area] = prior and prior ~= addon and "Bartender4 and Dominos" or addon
                if id == "possess" then notices.PossessActionBar = addon end
            end
            if not query or query.suggestions then return end
            local label = DisplayName(bar, bartender)
            if not label then return end
            local role = roles and C.Find(roles[tostring(id)])
            local rank = Match(query, label, addon, path, role)
            if rank then emit(query, bar, path, label, addon, role, rank) end
        end)
        return notices
    end

    -- A nil query requests only area notices. Unloaded addons allocate no lookup tables.
    function S.Collect(query, emit)
        local notices = CollectAddon("Bartender4", query, emit)
        return CollectAddon("Dominos", query, emit, notices)
    end

    function S.Notice(notices, path)
        if path == "MainActionBar" or path:match("^MultiBar%w+$") then return notices.actions end
        if path == "MainStatusTrackingBarContainer" or path == "SecondaryStatusTrackingBarContainer"
            or path == "StatusTrackingBarManager" then return notices.progress end
        if path == "ExtraActionButton1" or path == "ZoneAbilityFrame" then return notices.extra end
        if path == "MirrorTimerContainer" or path:match("^MirrorTimer%d+$") then return notices.mirror end
        if path == "PlayerCastingBarFrame" or path == "PetCastingBarFrame" then return notices.cast end
        return notices[path]
    end

    -- A set can span areas owned by different addons. Reuse the one menu snapshot.
    function S.PresetNotice(notices, path, members)
        if not members then return S.Notice(notices, path) end
        local found
        for _, member in ipairs(members) do
            local key = member.path == "MicroMenuContainer" and "MicroMenu" or member.path
            local provider = S.Notice(notices, key)
            if provider and found and provider ~= found then return "Bartender4 and Dominos" end
            found = provider or found
        end
        return found
    end

    function S.StillActive(item)
        if not Loaded(item.provider) then return false end
        local ok, found = pcall(VisitRegistry, item.provider, function(_, bar)
            return rawequal(bar, item.region)
        end)
        return ok and found == true
    end

    function S.IsWindowAnchor(item)
        return item.provider == "Dominos" and (item.display == "DominosFrameroll" or item.display == "DominosFramealerts")
    end
end
