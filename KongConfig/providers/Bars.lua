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
