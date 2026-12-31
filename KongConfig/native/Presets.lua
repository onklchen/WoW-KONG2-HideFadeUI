-- The catalog supplies single targets. Client-specific sets share the same draft builder.
local _, UI = ...
local M, W, B = UI.Model, UI.Controls, UI.Sidebar
local api, client = M.api, M.lib.Client
local P = {}
UI.Presets = P

local recipes = {}
local function Register(paths, rules, help, options)
    local recipe = options or {}
    recipe.rules, recipe.help = rules, help
    for path in paths:gmatch("%S+") do recipes[path] = recipe end
end

local modern = client.isMainline
local soft = UI.QuickConditions.soft
local target = soft and "with a target or soft enemy" or "with a target"
local hover = "Show on mouseover."
local combatTarget = "Show in combat, " .. target .. " or on mouseover."

Register("PlayerFrame", "combat target health warning mana",
    "Show in combat, " .. target .. ", for 3 seconds after health updates or on mouseover.\n\n"
    .. (modern and "Also show during Blizzard's low health warning or below 50% Mana or Energy."
        or "Also show below full health or below 50% Mana or Energy.")
    .. "\n\nWait 1 second before fading if combat ends last.", {delay = 1, padding = 15, secret = modern})
Register("TargetFrame", "range", "Dim your target to 60% when out of spell range. Use automatic range checks and switch instantly.",
    {noHover = true, alpha = .6, instant = true})
Register("FocusFrame FocusFrameToT", "combat", "Show in combat or on mouseover.")
Register("PetFrame", "pet", "Follow the Player Frame when linked. Also show for 3 seconds after each pet health update.",
    {noHover = true})
Register("PartyFrame CompactPartyFrame CompactRaidFrameContainer", "combat instance",
    "Show in combat, inside dungeons or raids, or on mouseover.", {alpha = .6})
Register("CompactRaidFrameManager MicroMenu", "", hover)
Register("PersonalResourceDisplayFrame", "combat target health",
    "Show in combat, " .. target .. ", for 3 seconds after health updates or on mouseover.")

Register("MainActionBar", "combat target cursor",
    "Show in combat, " .. target .. ", while dragging an item or spell, or on mouseover.")
Register("MultiBarBottomLeft MultiBarBottomRight", "combat cursor",
    "Show in combat, while dragging an item or spell, or on mouseover.")
Register("BagsBar", "cursor bags", "Show while a bag is open, while dragging an item or spell, or on mouseover.")
Register("MultiBarRight MultiBarLeft MultiBar5 MultiBar6 MultiBar7", "cursor",
    "Show while dragging an item or spell, or on mouseover.")
Register("StanceBar PetActionBar MultiCastActionBarFrame",
    "combat target", combatTarget)
Register("GamepadMainActionBarFrame", "combat target cursor",
    "Show in combat, " .. target .. " or while dragging an item or spell.", {noHover = true})

Register("StatusTrackingBarManager", "xp level",
    "Show for 5 seconds after gaining XP or leveling up, or on mouseover.")
for _, side in ipairs({"Main", "Secondary"}) do
    Register(side .. "StatusTrackingBarContainer", "status" .. side,
        "Show for 5 seconds when the displayed bar changes, or on mouseover.")
end
Register("Minimap", "", "Hide the entire minimap cluster until mouseover. Include addon buttons and Blizzard controls.",
    {map = true})
Register("BuffFrame", "combat", "Show in combat or on mouseover.")
Register("DurabilityFrame", "peace hideTaxi", "Show outside combat except on taxi flights. Mouseover still takes priority.")
Register("TotemFrame", "combat target", combatTarget)
if client.isRetail then Register("TalkingHeadFrame", "", hover) end

Register("QuestWatchFrame ObjectiveTrackerFrame", "quest npc",
    "Show for 5 seconds after supported quest activity, while interacting with an NPC or on mouseover.")
Register("ChatFrame1", "typing social", "Show while typing, for 8 seconds after a whisper, group, guild or officer message, or on mouseover. Include linked chat controls.",
    {linkChat = true, title = "Conversations", alternative = {
        linkChat = true, recentLines = true, title = "All messages", rules = "typing chat",
        help = "Show while typing, for 8 seconds after any new chat line or on mouseover. Include linked chat controls.",
    }})
Register("EssentialCooldownViewer UtilityCooldownViewer BuffIconCooldownViewer BuffBarCooldownViewer",
    "combat target", combatTarget)
Register("DamageMeter", "combat group", "Show in combat, in a party or raid, or on mouseover. Wait 10 seconds before fading after combat.", {delay = 10})

-- Keep the optional Behavior rows in sync with the frame recipes.
function P.ConditionKeys(path)
    local recipe = recipes[path]
    return recipe and recipe.rules or ""
end

local function Build(recipe, region)
    local record = M.NewRecord()
    record.mouseoverEnabled = not recipe.noHover
    if recipe.map then
        record.minimapButtons, record.minimapControls = true, true
        record.minimapHide, record.mouseoverArea = "cluster", {padding = 0}
    end
    local defaults = record.TriggerDefaults
    defaults.alphaOut = recipe.alpha
    if recipe.instant then defaults.secondsIn, defaults.secondsOut, defaults.secondsTillOut = 0, 0, 0 end
    if recipe.linkChat then
        record.linkChatParts, record.detailsOverrideAlpha = true, true
        defaults.secondsOut = 3
    end
    for key in recipe.rules:gmatch("%S+") do
        local first = #record + 1
        local options = key == "warning" and not modern and {threshold = 100} or nil
        local ok, reason = UI.QuickConditions.Append(record, key, options)
        if not ok then return nil, reason end
        if key == "combat" and recipe.delay then record[first].secondsTillOut = recipe.delay end
    end
    if recipe.padding and region then record.mouseoverArea = {padding = recipe.padding} end
    return record
end

local related = {
    MinimapCluster = {"Minimap", "MinimapZoneTextButton", "MinimapCluster.ZoneTextButton",
        "MiniMapTracking", "MinimapCluster.Tracking.Button", "TimeManagerClockButton"},
    StatusTrackingBarManager = {"MainStatusTrackingBarContainer", "SecondaryStatusTrackingBarContainer"},
    PartyFrame = {"CompactPartyFrame"}, ChatFrame1 = {"ChatFrame1EditBox"},
    FocusFrame = {"FocusFrameToT"},
}

local relatedPaths = {}
for _, children in pairs(related) do
    for _, path in ipairs(children) do relatedPaths[path] = true end
end

-- Only Add Preset knows about sets. Build the client roster before checking
-- availability so other clients' frames never contribute to skipped counts.
local multiple = "Multiple Frames"
local sets = {}
if modern then
    for _, recipe in ipairs({recipes.ChatFrame1, recipes.ChatFrame1.alternative}) do
        sets[#sets + 1] = {
            label = "Chat: " .. recipe.title, help = recipe.help,
            members = {{path = "ChatFrame1", recipe = recipe},
                {path = "QuickJoinToastButton", recipe = {rules = ""}}},
        }
    end
end

-- Keep the existing quick-condition suggestions and one portable recipe.
-- Only the numbered bars lose their individual Add Preset entries.
local numbered = {}
local function BarSet(label, description)
    local set = {label = label, group = label, help = description, members = {}}
    sets[#sets + 1] = set
    return set
end

local function AddBars(set, paths, recipe, numberedBar)
    for path in paths:gmatch("%S+") do
        if numberedBar then numbered[path] = true end
        local catalog = UI.FrameCatalog.Find(path)
        local name = catalog and catalog.name or (path == "MicroMenuContainer" and "Micro Menu" or "Main Menu Bar")
        set.help = set.help .. (#set.members == 0 and "\n\n" or ", ") .. name
        set.members[#set.members + 1] = {path = path, recipe = recipe or recipes[path],
            bounds = numberedBar or path == "MainMenuBar"}
    end
end

do
    local primary = BarSet("Action Bars Primary",
        "Reveal the main bars and their artwork together on mouseover, including empty slots and visible end caps. The main bars share group visibility in combat or " .. target .. ". Pet, stance, possess and progress bars keep their own rules.")
    local secondary = BarSet("Action Bars Secondary", "Reveal the five additional action bars together on mouseover, including empty slots.")
    local main, mouse = {rules = "combat target"}, {rules = ""}
    primary.visibility = main
    AddBars(primary, "MainActionBar MultiBarBottomLeft MultiBarBottomRight", main, true)
    AddBars(primary, "OverrideActionBar", main)
    AddBars(primary, "PetActionBar StanceBar PossessActionBar", mouse)
    if client.isForever or client.isClassicEra then
        AddBars(primary, client.isForever and "MultiCastActionBarFrame MicroMenuContainer" or "MainMenuBar MicroMenu", main)
        AddBars(primary, "BagsBar", main)
    end
    AddBars(primary, client.isForever and "StatusTrackingBarManager"
        or "MainStatusTrackingBarContainer SecondaryStatusTrackingBarContainer")
    AddBars(secondary, "MultiBarRight MultiBarLeft MultiBar5 MultiBar6 MultiBar7", mouse, true)
end

-- Existing records keep precedence, including the opposite side of a
-- parent/child relationship. Do not apply a second layer of opacity.
local overlaps = {
    StatusTrackingBarManager = related.StatusTrackingBarManager,
    MainStatusTrackingBarContainer = {"StatusTrackingBarManager"},
    SecondaryStatusTrackingBarContainer = {"StatusTrackingBarManager"},
    MicroMenuContainer = {"MicroMenu"}, MicroMenu = {"MicroMenuContainer"},
    MainActionBar = {"MainActionBar.EndCaps.LeftEndCap", "MainActionBar.EndCaps.RightEndCap", "MainActionBar.ActionBarPageNumber"},
    MainMenuBar = {"MainMenuBarArtFrame"},
}

local function Overlaps(path, configured)
    local others = overlaps[path]
    if not others then return false end
    for _, other in ipairs(others) do
        local region = api.ResolvePath(other)
        if configured[B.Key(other)] or (region and (configured[region] or api.Registered(region) or UI.pendingByRegion[region])) then
            return true
        end
    end
    return false
end

local function MemberTarget(path)
    local region, canonical = api.ResolvePath(path)
    local configured = B.configured or {}
    if configured[B.Key(path)] or (region and (configured[region] or api.Registered(region) or UI.pendingByRegion[region])) then
        return nil, "managed"
    end
    if not canonical then return nil, "unsuitable" end
    if Overlaps(path, configured) then return nil, "overlap" end
    if region == nil then return nil, "missing" end
    if not api.CanReadRegion(region) or api.IsReservedRegion(region)
        or not UI.Picker.SearchCandidate(region, canonical) then return nil, "unsuitable" end
    return region, canonical
end

local function SetChoices(categories, conflicts)
    if not sets[1] then return end
    local checked = {}
    for _, set in ipairs(sets) do
        local targets = {}
        for i, member in ipairs(set.members) do
            local path = member.path
            if checked[path] == nil then checked[path] = MemberTarget(path) or false end
            if checked[path] then targets[i] = checked[path] end
        end
        if next(targets) then
            local section = categories[multiple] or {}
            categories[multiple] = section
            section[#section + 1] = {set = set, targets = targets, conflict = conflicts[set.members[1].path]}
        end
    end
end

local function FreeGroupName(base)
    local groups = UI.MouseoverGroups
    local used = {}
    for _, item in ipairs(groups.Choices()) do
        used[item.id:lower()], used[item.name:lower()] = true, true
    end
    for id in pairs(groups.changes) do used[id:lower()] = true end
    local name, number = base, 2
    while used[name:lower()] do
        name, number = base .. " - " .. number, number + 1
    end
    return groups.AvailableName(name)
end

local function SetStatus(count, skipped, group)
    local text = "Added " .. count .. (count == 1 and " frame" or " frames")
    if group then text = text .. " to " .. group end
    local reasons = {}
    for _, key in ipairs({"managed", "missing", "unsuitable", "overlap"}) do
        if skipped[key] > 0 then
            reasons[#reasons + 1] = skipped[key] .. " " .. (key == "managed" and "already managed" or key)
        end
    end
    if #reasons > 0 then text = text .. ". Skipped " .. table.concat(reasons, ", ") end
    UI.Status(text .. ".")
end

local function AddSet(item)
    UI.FlushEdits()
    UI.RefreshList()
    local members, seen = {}, {}
    local skipped = {managed = 0, missing = 0, unsuitable = 0, overlap = 0}
    for i, member in ipairs(item.set.members) do
        local region, path = MemberTarget(member.path)
        if not region then
            skipped[path] = skipped[path] + 1
        elseif seen[region] then
            skipped.managed = skipped.managed + 1
        elseif region ~= item.targets[i] or not api.CheckPath(path, region) then
            skipped.unsuitable = skipped.unsuitable + 1
        else
            local record, reason = Build(member.recipe or recipes[member.path], region)
            if not record then UI.Status(reason); return end
            -- Bounds belong to the member, never to the shared rule source.
            if member.bounds then record.mouseoverArea = {padding = 0} end
            seen[region] = true
            members[#members + 1] = {region = region, path = path, record = record,
                follow = item.set.visibility and member.recipe == item.set.visibility}
        end
    end
    local group, problem
    if #members > 0 then
        if item.set.group then
            group, problem = FreeGroupName(item.set.group)
            if not group then UI.Status(problem); return end
        end
        -- Build a separate source even if the first main bar was skipped.
        -- Followers keep a complete local fallback for opt-out and exchange.
        local source
        if group and item.set.visibility then
            source, problem = Build(item.set.visibility)
            if not source then UI.Status(problem); return end
        end
        UI.window.search:SetText("")
        B.Reveal(UI.StagePreset(members, group, source))
    end
    SetStatus(#members, skipped, group)
end

local function Candidates()
    local categories, seen, taken, conflicts = {}, {}, {}, {}
    local configured = B.configured or {}
    local entries = {}
    for _, entry in ipairs(UI.FrameCatalog.entries) do
        local path = entry.path
        local recipe = recipes[path]
        -- A configured child can overlap a preset even without a preset of its own.
        if recipe or relatedPaths[path] then
            local region, canonical = api.ResolvePath(path)
            if configured[B.Key(path)] or (region and (configured[region] or api.Registered(region) or UI.pendingByRegion[region])) then
                taken[path] = entry.name
            elseif recipe and not numbered[path] and not (modern and recipe.linkChat) and region and not seen[region] and UI.Picker.SearchCandidate(region, canonical) then
                seen[region] = true
                entries[#entries + 1] = {entry = entry, path = path, recipe = recipe, region = region}
            end
        end
    end
    for parent, children in pairs(related) do
        for _, name in ipairs(children) do
            if taken[parent] then conflicts[name] = taken[parent] end
            if taken[name] then conflicts[parent] = taken[name] end
        end
    end
    for _, item in ipairs(entries) do
        local category = B.Auto({index = item.path, region = item.region})
        if category == "Chat" then category = "Other" end
        local section = categories[category] or {}
        categories[category] = section
        item.conflict = conflicts[item.path]
        section[#section + 1] = item
        if item.recipe.alternative then
            section[#section + 1] = {entry=item.entry, path=item.path, region=item.region,
                conflict=item.conflict, recipe=item.recipe.alternative}
        end
    end
    SetChoices(categories, conflicts)
    return categories
end

local function Add(item)
    if UI.window.fullLayout or UI.SyncProfile() then UI.RefreshList(); return end
    if item.profile ~= api.Profile() then UI.Status(api.StaleEdit); return end
    if item.set then return AddSet(item) end
    local region, path = api.ResolvePath(item.path)
    if not region or region ~= item.region or api.Registered(region) or UI.pendingByRegion[region] then
        UI.Status("This frame changed. Open Add Preset again.")
        return
    end
    local record, reason = Build(item.recipe, region)
    if not record then UI.Status(reason); return end
    UI.window.search:SetText("")
    local entry, problem = UI.PickRegion(region, path, record)
    if entry and not problem then
        B.Reveal(entry)
    end
end

-- Only the delivery warning follows a recipe to an unrelated frame.
local function PresetHelp(recipe, region, path, help)
    if region then help = UI.Compatibility.FrameHelp(region, path, help) end
    if recipe.recentLines then return UI.Compatibility.ConditionHelp("Message Received in Chat", help) end
    return help
end

local function Choice(item, notices)
    item.profile = api.Profile()
    local first = item.set and item.set.members[1]
    local recipe = first and (first.recipe or recipes[first.path]) or item.recipe
    local name = item.set and item.set.label or item.entry.name
    local help = item.set and item.set.help or recipe.help
    if not first and recipe.title then name = "Chat: " .. recipe.title end
    if recipe.linkChat then
        help = help .. "\n\nThe chat window fades out over 3 seconds with Override Alpha Control enabled."
        if item.set then help = help .. " Quick Join appears independently on mouseover." end
    end
    if recipe.alpha and not recipe.instant then
        help = help .. "\n\nFade to " .. math.floor(recipe.alpha * 100 + .5) .. "% opacity otherwise."
    end
    help = PresetHelp(recipe, first and item.targets[1] or item.region, first and first.path or item.path, help)
    if item.conflict then help = help .. "\n\nVisibility may overlap with " .. item.conflict .. "." end
    if recipe.secret then name = name .. "  " .. W.ColorText(W.colors.secret, "Secret") end
    local provider = notices and UI.SearchProviders.PresetNotice(notices, item.path, item.set and item.set.members)
    if provider then
        name = W.ColorText(W.colors.warning, "!  ") .. name
        help = help .. "\n\nActive bars from " .. provider .. ". This preset still uses Blizzard frames."
            .. " For an addon bar, use Frame Search, then choose Use Frame Preset... in its settings."
            .. "\n\nDisable fading for that bar in the addon or enable Override Alpha Control in Kong."
    end
    return {label = name, help = help, action = function() Add(item) end}
end

-- Recipes are independent of their source frame. Only native relationships and
-- status slots require the actual Blizzard target.
local function SelectedTarget(entry, draft, profile)
    if UI.selected ~= entry or UI.draft ~= draft or api.Profile() ~= profile or not UI.EntryCurrent(entry) then return false end
    if entry.group then return true end
    if entry.temporary then return UI.pendingByRegion[entry.region] == entry end
    return UI.CurrentRegion(entry) == entry.region
end

local function NativeTarget(entry, path)
    return entry.region ~= nil and api.ResolvePath(path) == entry.region
end

local function StatusRecipe(path)
    return path == "MainStatusTrackingBarContainer" or path == "SecondaryStatusTrackingBarContainer"
end

local function RecipeChoice(entry, catalog, recipe)
    local path = catalog.path
    local native = NativeTarget(entry, path)
    local status = StatusRecipe(path)
    local help = recipe.help
    if recipe.linkChat and not native then
        help = help:gsub(" Include linked chat controls%.", "") .. "\n\nChat controls are not linked to this frame."
    elseif path == "PetFrame" and not native then
        help = help:gsub("Follow the Player Frame when linked%. Also show", "Show")
    end
    if recipe.alpha and not recipe.instant then
        help = help .. "\n\nFade to " .. math.floor(recipe.alpha * 100 + .5) .. "% opacity otherwise."
    end
    help = PresetHelp(recipe, native and entry.region, entry.index, help)
    return {path = path, recipe = recipe, label = recipe.title and ("Chat: " .. recipe.title) or (path == "MainActionBar" and "Action Bar" or catalog.name),
        category = B.Auto({index = path}), help = help, secret = recipe.secret,
        unavailable = status and not native, reason = status and not native and "Requires the corresponding Blizzard status bar." or nil}
end

-- Template paste replaces an entire section. A preset overrides only the
-- values it declares. In particular a combat delay belongs to combat alone.
local function PreserveVisibility(result, previous, selected, source)
    local function Merge(target, old, overrides)
        for _, key in ipairs(M.fadeFields) do
            local value = overrides and overrides[key]
            if value == nil and old then value = old[key] end
            target[key] = value
        end
    end
    if selected.mouseover then Merge(M.Mouseover(result), M.Mouseover(previous), nil) end
    if not selected.fade or not source.fade then return end
    Merge(result.TriggerDefaults, previous.TriggerDefaults, source.fade.defaults)
    local old = M.Rules(previous)
    for i, item in ipairs(M.Rules(result)) do
        local trigger = item.trigger
        local rule = source.conditions[i]
        local matches = rule and M.Equal(M.RuleCondition(trigger), M.RuleCondition(rule))
        Merge(trigger, old[i] and old[i].trigger, matches and source.fade.rules[i] or nil)
    end
end

local function ApplyRecipe(entry, draft, profile, item)
    if not SelectedTarget(entry, draft, profile) then UI.Status(api.StaleEdit); return end
    if item.unavailable or (StatusRecipe(item.path) and not NativeTarget(entry, item.path)) then
        UI.Status("Requires the corresponding Blizzard status bar."); return
    end
    local recipe = item.recipe
    local record, reason = Build(recipe, nil)
    if not record then UI.Status(reason); return end
    local overrides = recipe.linkChat or recipe.alpha ~= nil or recipe.instant == true or recipe.delay ~= nil
    local scopes = {conditions = true, fade = overrides, mouseover = true, groups = false}
    local bundle = UI.Templates.Transfer({record = record, groups = {}}, scopes)
    UI.PasteSettings(bundle, "Replace sections with preset", function(result, selected)
        if not SelectedTarget(entry, draft, profile) then return false, api.StaleEdit end
        if StatusRecipe(item.path) and not NativeTarget(entry, item.path) then
            return false, "Requires the corresponding Blizzard status bar."
        end
        PreserveVisibility(result.record, draft.record, selected, bundle)
        if not selected.mouseover then return true end
        result.groups = M.Copy(draft.groups)
        if recipe.linkChat and NativeTarget(entry, item.path) then result.record.linkChatParts = true end
        if recipe.padding and not entry.group then
            result.record.mouseoverArea = {padding = recipe.padding}
        end
        return true
    end, {fade = overrides and "Visibility (preset overrides only)" or "Visibility (unchanged)",
        mouseover = "Mouseover (keep groups)", other = "Behavior (unchanged)"})
end

local function DeleteSaved(name, label, bundle)
    W.Message("Delete preset", "Delete the account-wide preset " .. label .. "? Existing frames will keep their settings.", function()
        local removed = UI.Storage.Delete(name, bundle)
        UI.Status(removed and "Preset deleted." or "Preset changed. Open the list again.")
    end)
end

-- Both entry points use the same account-wide library. Only the rule
-- toolbar appends, so a saved preset never silently replaces existing rules.
function P.Saved(rulesOnly)
    local items, draft = {}, UI.draft
    for name, bundle in pairs(UI.Storage.Templates()) do
        if type(name) == "string" and name ~= "" then
            local valid, reason = UI.Templates.ValidateBundle(bundle)
            local scopes = valid and bundle.scopes or {}
            local rules = scopes.conditions and #bundle.conditions > 0
            if not rulesOnly or rules then
                local parts = {}
                if scopes.conditions then parts[#parts + 1] = "Conditions" end
                if scopes.fade then parts[#parts + 1] = "Visibility" end
                if scopes.mouseover then parts[#parts + 1] = "Mouseover" end
                if scopes.groups or scopes.groups == nil and scopes.mouseover then parts[#parts + 1] = "Group Memberships" end
                if scopes.other then parts[#parts + 1] = "Behavior" end
                local label = name:gsub("|", "||")
                local item = {label = label, category = "My Presets", categoryOrder = -1,
                    description = valid and table.concat(parts, " · ") or "Invalid preset",
                    reason = reason, unavailable = not valid or UI.groupView and not (scopes.conditions or scopes.fade or scopes.mouseover),
                    help = rulesOnly and "Add rules and their own fades. Keep existing settings." or "Replace selected sections. Apply saves your changes.",
                    removePreset = function() DeleteSaved(name, label, bundle) end}
                item.action = function()
                    if draft ~= UI.draft or UI.Storage.Templates()[name] ~= bundle then UI.Status(api.StaleEdit); return end
                    if not rulesOnly then
                        UI.PasteSettings(bundle, "Replace sections - " .. label, nil, nil, true)
                        return
                    end
                    UI.FlushEdits()
                    local result, problem, stats = UI.Templates.AppendSaved(draft, bundle)
                    if not result then UI.Status(problem); return end
                    UI.Rules.Reset()
                    UI.draft = result
                    UI.MarkDirty()
                    UI.RenderPanel()
                    UI.Status(("Added %d. Duplicates: %d. Rejected: %d."):format(stats.added, #stats.duplicates, #stats.rejected))
                end
                items[#items + 1] = item
            end
        end
    end
    table.sort(items, function(a, b)
        if a.label:lower() == b.label:lower() then return a.label < b.label end
        return a.label:lower() < b.label:lower()
    end)
    return items
end

function P.UseSelected()
    UI.FlushEdits()
    local entry, draft, profile = UI.selected, UI.draft, api.Profile()
    if not entry or entry.defaults or not draft or UI.MouseoverGroups.Active(draft) then return end
    if not SelectedTarget(entry, draft, profile) then UI.Status(api.StaleEdit); return end
    local items = P.Saved(false)
    for _, catalog in ipairs(UI.FrameCatalog.entries) do
        local recipe = recipes[catalog.path]
        local restricted = recipe and M.MapSelection() and modern and (recipe.secret or recipe.rules == "range")
        if recipe and not restricted and not recipe.map and (not numbered[catalog.path] or catalog.path == "MainActionBar") then
            items[#items + 1] = RecipeChoice(entry, catalog, recipe)
            if recipe.alternative then items[#items + 1] = RecipeChoice(entry, catalog, recipe.alternative) end
        end
    end
    W.Choose(entry.group and "Use Frame Preset on Group" or "Use Frame Preset", items, function(item)
        if item.removePreset then
            if SelectedTarget(entry, draft, profile) and not item.unavailable then item.action() end
            return
        end
        ApplyRecipe(entry, draft, profile, item)
    end)
end

-- At most three columns. Score actual heights including repeated headers.
-- Prefer an intact category when splitting it would save only one row.
local function ColumnEnds(rows, columns)
    local n = #rows
    if columns <= 1 or n <= 1 then return {n} end
    local function Height(i, j)
        if i > j then return 0 end
        return j-i+2 + rows[j].section-rows[i].section
    end
    local best, a, b = math.huge
    for i = 1, n-columns+1 do
        local first = Height(1,i)
        local split = rows[i].section == rows[i+1].section and 1 or 0
        for j = columns == 2 and n or i+1, columns == 2 and n or n-1 do
            local second, third = Height(i+1,j), Height(j+1,n)
            local cuts = split + (j < n and rows[j].section == rows[j+1].section and 1 or 0)
            local score = 10*math.max(first, second, third) + 11*cuts
                - math.min(first, second, columns == 2 and second or third)
            if score < best then best, a, b = score, i, j end
        end
    end
    return columns == 2 and {a,n} or {a,b,n}
end

local function Grid(categories, columns)
    local entries, rows, section = {}, {}, 0
    local notices = UI.SearchProviders.Collect()
    for i = 0, #B.categories do
        local name = i == 0 and multiple or B.categories[i]
        local items = categories[name]
        if items and #items > 0 then
            section = section + 1
            for _, item in ipairs(items) do
                rows[#rows+1] = {section=section, name=name, choice=Choice(item, notices)}
            end
        end
    end
    local ends = ColumnEnds(rows, math.min(columns, #rows))
    local first = 1
    for column, last in ipairs(ends) do
        local line, previous = 0
        for i = first, last do
            local row = rows[i]
            if previous ~= row.section then
                entries[#entries+1] = {label=row.name, heading=true, disabled=true, column=column, line=line}
                previous, line = row.section, line+1
            end
            row.choice.column, row.choice.line = column, line
            entries[#entries+1] = row.choice
            line = line+1
        end
        first = last+1
    end
    return entries, #ends
end

function P.Open(button)
    W.HideTooltip(button)
    if W.menu and W.menu:IsShown() and W.menu.keepAnchor == button then W.menu:Hide(); return end
    UI.window.search:ClearFocus()
    UI.FrameSearch.Close()
    UI.FlushEdits()
    UI.RefreshList()
    local categories, count, frames = Candidates(), 0, 0
    for _, items in pairs(categories) do
        count, frames = count + #items + 1, frames + #items
    end
    local scale = UIParent:GetEffectiveScale() / button:GetEffectiveScale()
    local available = UIParent:GetWidth() * scale - 64
    local columns = math.max(1, math.min(3, math.ceil(count / 12), math.floor(available / 234)))
    local entries, used = Grid(categories, columns)
    if frames == 0 then
        entries[1] = {label = "No more presets available", disabled = true, column = 1, line = 0}
    end
    local lines = math.max(1, math.min(12, math.floor(((button:GetTop() or 460) - 36) / 28)))
    W.Menu(button, entries, nil, nil, {above = true, keepAnchor = true, grid = used,
        intro = "These presets use Blizzard frames. For an addon frame, add it first, then open its settings and choose Use Frame Preset...",
        minWidth = used * 234 + 12, maxHeight = lines * 28})
end
