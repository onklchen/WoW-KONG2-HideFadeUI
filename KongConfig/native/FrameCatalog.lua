-- Frame Catalog
do
    -- Register known frame paths and searchable labels by client.
    local _, UI = ...
    local M = UI.Model
    local api, client = M.api, M.lib.Client
    local C = {entries = {}, suggestions = {}}
    UI.FrameCatalog = C

    local byPath = {}

    -- Field-only aliases stay out of automatic suggestions and picker boundaries.
    C.fieldHints = {}
    for i = 1, 6 do
        C.fieldHints[i] = {trigger = "private", key = "debuffframeprivateauraanchor" .. i,
            path = "DebuffFrame.privateAuraAnchor" .. i}
    end

    function C.Fold(text)
        return (text:lower():gsub("[^%w\128-\255]", ""))
    end

    function C.Query(text)
        local query = {key = C.Fold(text), words = {}}
        for word in text:lower():gmatch("[%w\128-\255]+") do
            query.words[#query.words + 1] = word
        end
        return query
    end

    function C.Rank(text, query)
        if query.key == "" then return end
        if text == query.key then return 0 end
        local at = text:find(query.key, 1, true)
        if at then return at == 1 and 1 or 2 end
        if #query.words < 2 then return end
        for _, word in ipairs(query.words) do
            if not text:find(word, 1, true) then return end
        end
        return 3
    end

    function C.Match(entry, query)
        local best
        for _, key in ipairs(entry.keys) do
            local rank = C.Rank(key, query)
            if rank == 0 then return rank end
            if rank and (not best or rank < best) then best = rank end
        end
        return best
    end

    function C.Find(path, region, name)
        local entry = path and byPath[path]
        if entry then return entry end
        entry = name and byPath[name]
        if entry and region and api.ResolvePath(entry.path) == region then return entry end
    end

    -- Register paths in preference order. Only entries with a suggestion group
    -- compete for space when the search field is empty.
    local function Register(popularity, rows)
        for _, row in ipairs(rows) do
            local name, path, aliases, group = unpack(row)
            local entry = {name = name, path = path, popularity = popularity,
                order = #C.entries + 1, group = group, keys = {C.Fold(name), C.Fold(path)}}
            for alias in aliases:gmatch("[^|]+") do
                entry.keys[#entry.keys + 1] = C.Fold(alias)
            end
            C.entries[#C.entries + 1] = entry
            byPath[api.PathKey(path)] = entry
            byPath[path] = entry
            if group then C.suggestions[#C.suggestions + 1] = entry end
        end
    end

    Register(4, {
        {"Player Frame", "PlayerFrame", "player unit frame|self frame", "player"},
        {"Target Frame", "TargetFrame", "target unit frame", "target"},
        {"Focus Frame", "FocusFrame", "focus unit frame", "focus"},
        {"Pet Frame", "PetFrame", "pet unit frame|companion frame", "pet"},
        {"Raid-Style Party Frames", "CompactPartyFrame", "party frames|party raid frames|group frames", "party"},
        {"Party Frames", "PartyFrame", "group frames|party unit frames", "party"},
        {"Player Cast Bar", "PlayerCastingBarFrame", "cast bar|casting bar|spell cast bar|CastingBarFrame", "cast"},
    })

    Register(3, {
        {"Main Action Bar", "MainActionBar", "action bar|action bar 1|bar 1|main bar", "action"},
        {"Minimap", "Minimap", "mini map|map surface", "minimap"},
        {"Raid Frames", "CompactRaidFrameContainer", "raid unit frames|raid group frames", "raid"},
        {"Quest Tracker", client.isClassicEra and "QuestWatchFrame" or "ObjectiveTrackerFrame",
            "objective tracker|quest watch|quest log tracker|quest objectives|ObjectiveTrackerFrame|QuestWatchFrame", "quests"},
        {"Main Chat Window", "ChatFrame1", "chat|chat window|general chat", "chat"},
        {"Buffs", "BuffFrame", "buff icons|player buffs|beneficial auras", "buffs"},
        {"Debuffs", "DebuffFrame", "debuff icons|player debuffs|harmful auras", "debuffs"},
        {"Micro Menu", "MicroMenu", "micro bar|micro buttons|menu buttons", "micro"},
        {"Bag Bar", "BagsBar", "bags|bag buttons|backpack bar", "bags"},
        {"Experience Bar", "MainStatusTrackingBarContainer", "xp bar|exp bar|main progress bar|experience", "progress"},
        {"Secondary Progress Bar", "SecondaryStatusTrackingBarContainer", "reputation bar|rep bar|honor bar"},
        {"Progress Bars", "StatusTrackingBarManager", "xp and reputation|xp and honor|xp bar|experience bar|status tracking bars"},
        {"Minimap and Surrounding UI", "MinimapCluster", "minimap cluster|full minimap|minimap buttons"},
        {"Action Bar 2", "MultiBarBottomLeft", "bar 2|bottom left bar"},
        {"Action Bar 3", "MultiBarBottomRight", "bar 3|bottom right bar"},
        {"Action Bar 4", "MultiBarRight", "bar 4|right bar"},
        {"Action Bar 5", "MultiBarLeft", "bar 5|second right bar|left bar"},
        {"Action Bar 6", "MultiBar5", "bar 6"},
        {"Action Bar 7", "MultiBar6", "bar 7"},
        {"Action Bar 8", "MultiBar7", "bar 8"},
        {"Stance Bar", "StanceBar", "form bar|shapeshift bar|stance action bar"},
        {"Pet Action Bar", "PetActionBar", "pet bar|pet abilities"},
    })

    if client.isClassicEra then
        for index = 1, 5 do
            Register(3, {{"Boss " .. index .. " Frame", "Boss" .. index .. "TargetFrame", "boss frames|boss unit frames"}})
        end
    else
        Register(3, {{"Boss Frames", "BossTargetFrameContainer", "boss unit frames|boss target frames"}})
    end

    if client.isMainline then
        Register(3, {
            {"Essential Cooldowns", "EssentialCooldownViewer", "cooldown manager|CDM|CDM essentials", "cooldowns"},
            {"Utility Cooldowns", "UtilityCooldownViewer", "cooldown manager|CDM|CDM utility", "cooldowns"},
            {"Tracked Buff Icons", "BuffIconCooldownViewer", "cooldown manager|CDM|CDM buff icons", "cooldowns"},
            {"Tracked Buff Bars", "BuffBarCooldownViewer", "cooldown manager|CDM|CDM buff bars", "cooldowns"},
            {"Blizzard Damage Meter", "DamageMeter", "damage meter|dps meter|dps tracker", "damage"},
        })
        Register(2, {
            {"Arena Enemy Frames", "CompactArenaFrame", "arena frames|arena opponents|arena unit frames"},
            {"Arena Enemy Frame Container", "ArenaEnemyFramesContainer", "arena frames|arena opponents|arena unit frames"},
            {"Totem Frame", "TotemFrame", "totem icons|totem timer|totem timers|totems"},
        })
    elseif client.isClassicEra then
        Register(2, {{"Arena Enemy Frames", "ArenaEnemyFrames", "arena frames|arena opponents|arena unit frames"}})
    end

    Register(2, {
        {"Raid Manager", "CompactRaidFrameManager", "raid control|raid controls|raid control tab"},
        {"Chat Input", "ChatFrame1EditBox", "chat edit box|chat input box|chat text entry"},
    })

    if client.isForever then
        Register(2, {
            {"Totem Action Bar", "MultiCastActionBarFrame", "totem bar|shaman bar|totems"},
            {"Main-Hand Swing Timer", "SwingTimerMainHandFrame", "swing timer|main hand timer"},
            {"Off-Hand Swing Timer", "SwingTimerOffHandFrame", "swing timer|off hand timer"},
            {"Ranged Swing Timer", "SwingTimerRangedFrame", "swing timer|ranged attack timer"},
        })
    end

    Register(1, {
        {"Target of Target", "TargetFrameToT", "tot|target of target frame"},
        {"Focus Target", "FocusFrameToT", "focus target frame"},
        {"Pet Cast Bar", "PetCastingBarFrame", "pet casting bar|pet spell cast"},
        {"Queue Status Button", client.isClassicEra and "MiniMapBattlefieldFrame" or "QueueStatusButton",
            "queue eye|queue icon|battleground queue"},
        {"Durability Doll", "DurabilityFrame", "durability indicator|broken gear icon"},
        {"Possess Bar", "PossessActionBar", "possess action bar|mind control bar"},
        {"Vehicle Action Bar", "OverrideActionBar", "vehicle bar|override action bar"},
        {"Leave Vehicle Button", "MainMenuBarVehicleLeaveButton", "exit vehicle|vehicle exit"},
        {"Extra Action Button", "ExtraActionButton1", "extra ability|boss button|encounter button"},
        {"Top-Center Objective Widgets", "UIWidgetTopCenterContainerFrame", "battleground score|objective widgets"},
        {"Widgets Below Minimap", "UIWidgetBelowMinimapContainerFrame", "minimap widgets|zone widgets"},
        {"Alternate Power Bar", "PlayerPowerBarAlt", "alternate resource bar|encounter resource|alt power"},
        {"Minimap Zone Name", client.isClassicEra and "MinimapZoneTextButton" or "MinimapCluster.ZoneTextButton",
            "zone text|zone name|minimap zone text"},
        {"Minimap Tracking", client.isClassicEra and "MiniMapTracking" or "MinimapCluster.Tracking.Button",
            "tracking button|tracking menu|tracking icon"},
        {"Minimap Mail Icon", client.isClassicEra and "MiniMapMailFrame" or "MinimapCluster.IndicatorFrame.MailFrame",
            "mail indicator|new mail icon"},
        {"Minimap Clock", "TimeManagerClockButton", "clock|time manager"},
    })

    if client.isMainline then
        Register(1, {
            {"Minimap Day/Night Indicator", "MinimapCluster.DielFrame", "diel|sun|moon|day night"},
            {"Addon Compartment", "AddonCompartmentFrame", "minimap addons|addon buttons"},
            {"Personal Resource Display", "PersonalResourceDisplayFrame", "prd|personal resource bar|personal health bar"},
            {"Zone Ability Button", "ZoneAbilityFrame", "zone ability|zone action button"},
            {"Vehicle Seat Indicator", "VehicleSeatIndicator", "vehicle seats|seat indicator"},
            {"Encounter Bar", "EncounterBar", "encounter resource|encounter power"},
            {"Breath and Fatigue Timers", "MirrorTimerContainer", "breath timer|fatigue timer|mirror timers"},
            {"Talking Head", "TalkingHeadFrame", "npc portrait|npc dialog"},
        })
    elseif client.isClassicEra then
        for index = 1, 3 do
            Register(1, {{"Breath / Fatigue Timer " .. index, "MirrorTimer" .. index, "breath timer|fatigue timer|mirror timers"}})
        end
    end

    if client.isForever then
        Register(1, {
            {"Controller Action Bars", "GamepadMainActionBarFrame", "gamepad bars|controller bars"},
            {"Controller Button Prompts", "GamepadPersistentInputLegend", "gamepad prompts|controller legend|gamepad legend"},
            {"Controller Aim Dot", "GamepadReticle", "gamepad reticle|controller reticle|crosshair"},
        })
    end
end

-- Frame Discovery
do
    -- Session data only. Callers own their result lists and sample live state themselves.
    local _, UI = ...
    local M, C = UI.Model, UI.FrameCatalog
    local CanRead, secret = M.api.CanReadRegion, M.lib.IsSecretValue
    local D = {}
    UI.FrameDiscovery = D
    local function Public(v) return not secret(v) end
    local function WeakKeys() return setmetatable({}, {__mode = "k"}) end
    local names, traits, parents, recent, catalog
    local lifetime, capacity = .75, 8
    D.lifetime = lifetime

    function D.Reset()
        names, traits, D.paths = WeakKeys(), WeakKeys(), WeakKeys()
        parents, recent, catalog = {}, {}, nil
    end
    D.Reset()

    function D.Catalog()
        if catalog then return catalog end
        catalog = {}
        for _, entry in ipairs(C.entries) do
            local ok, f, path = pcall(M.api.ResolvePath, entry.path)
            if ok and Public(f) and CanRead(f) and Public(path) and type(path) == "string" and not catalog[f] then
                catalog[f] = path
            end
        end
        return catalog
    end

    local function ReadName(f) return f:GetName() end
    function D.Name(f)
        if not CanRead(f) then return end
        local cached = names[f]
        if type(cached) == "string" then return cached end
        if cached and GetTime() < cached then return end
        local ok, name = pcall(ReadName, f)
        if not ok or not Public(name) then return end
        if type(name) == "string" and name ~= "" then
            names[f] = name
            return name
        end
        names[f] = GetTime() + lifetime
    end

    local function ReadType(f) return f:IsObjectType("Frame") end
    local function Helper(key)
        return key:match("privateauraanchor%d*$") or key:match("aurabutton%d+$")
            or key:match("debuffbutton%d+$") or key:match("buffbutton%d+$")
            or key:match("anchorframe%d+$") or key:match("anchor%d+$")
    end

    -- Cache stable traits only. Alternate paths to the same object may differ.
    function D.Classify(item)
        local f = item.region
        if not CanRead(f) then return end
        local t = traits[f]
        if not t or t.path ~= item.path then
            local name = D.Name(f)
            local ok, frame = pcall(ReadType, f)
            local key = C.Fold(item.path)
            t = {path = item.path, name = name, frame = ok and Public(frame) and frame == true,
                helper = not not (Helper(key) or name and Helper(C.Fold(name)) or item.path:find(":ChildByID(", 1, true)),
                standard = C.Find(item.path, f, name)}
            traits[f] = t
        end
        item.standard = item.standard or t.standard
        item.frame, item.namedFrame = t.frame, t.frame and t.name ~= nil
        item.technical = not item.standard and (not t.frame or t.helper or item.automaticExcluded
            or not t.name and (item.hidden or item.unknown)) or false
        item.priority = item.standard and 1 or item.technical and 3 or 2
        return item
    end

    local function Counts(f) return f:GetNumChildren(), f:GetNumRegions() end
    function D.HasRegions(f)
        if not CanRead(f) then return false end
        local ok, n = pcall(f.GetNumRegions, f)
        return ok and Public(n) and type(n) == "number" and n > 0
    end
    function D.HasChildren(f)
        if not CanRead(f) then return false end
        local ok, n, r = pcall(Counts, f)
        return ok and (Public(n) and type(n) == "number" and n > 0
            or Public(r) and type(r) == "number" and r > 0)
    end

    -- Only retain the roots being browsed. A frames-only request never marks the
    -- list of textures, font strings or deeper descendants as complete.
    function D.Snapshot(root)
        local now = GetTime()
        local entry = parents[root]
        if entry then
            for i, f in ipairs(recent) do
                if f == root then table.remove(recent, i); break end
            end
        elseif #recent >= capacity then
            parents[table.remove(recent, 1)] = nil
        end
        recent[#recent + 1] = root
        if not entry or now >= entry.expires then
            entry = {expires = now + lifetime}
            parents[root] = entry
        end
        return entry
    end

    local function Append(list, f, method)
        if type(method) ~= "function" then return end
        local ok, values = pcall(function() return {method(f)} end)
        if not ok then return end
        for _, child in ipairs(values) do
            if #list == 256 then list.limited = true; break end
            if Public(child) then list[#list + 1] = child end
        end
    end

    function D.Children(f, framesOnly, root)
        if not CanRead(f) then return {} end
        local entry = root and D.Snapshot(f) or parents[f]
        if entry and GetTime() >= entry.expires then entry = nil end
        if entry and not framesOnly and entry.all then return entry.all end
        local frames = entry and entry.frames
        if not frames then
            frames = {}
            Append(frames, f, f.GetChildren)
            if entry then entry.frames = frames end
        end
        if framesOnly then return frames end
        local all = frames
        if entry then
            all = {limited = frames.limited}
            for i, frame in ipairs(frames) do all[i] = frame end
            entry.all = all
        end
        Append(all, f, f.GetRegions)
        return all
    end

    local function ReadParent(f) return f:GetParent() end
    function D.Distance(f, root, boundaries)
        for i = 1, 8 do
            if not CanRead(f) then return end
            local ok, parent = pcall(ReadParent, f)
            if not ok or not Public(parent) or not parent then return end
            if parent == root then return i end
            if parent == UIParent or boundaries and (boundaries[parent] or UI.Picker.Independent(parent)) then return end
            f = parent
        end
    end

    function D.Curated(root)
        local snapshot = D.Snapshot(root)
        if not snapshot.curated then
            local nodes, index = {}, D.Catalog()
            for f, path in pairs(index) do
                if f ~= root then
                    local depth = D.Distance(f, root, index)
                    if depth then nodes[#nodes+1] = {region=f, path=path, depth=depth} end
                end
            end
            snapshot.curated = nodes
        end
        return snapshot.curated
    end

    local function KeyPath(key)
        if type(key) == "string" then
            return '["' .. key:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"]'
        elseif type(key) == "number" and key == math.floor(key) then return "[" .. key .. "]" end
    end

    -- Only tables and userdata can be a region or lead to one. Count every
    -- field against the original budget and keep deterministic alias order.
    local function ObjectKeys(object, budget)
        local keys = {}
        local secret = M.lib.IsSecretValue
        for key, value in pairs(object) do
            if budget.fields <= 0 then break end
            budget.fields = budget.fields - 1
            if not secret(key) and type(key) == "string" and not secret(value) then
                local kind = type(value)
                if kind == "table" or kind == "userdata" then keys[#keys + 1] = key end
            end
        end
        table.sort(keys)
        return keys
    end

    local function ChildID(target)
        if type(target.GetID) ~= "function" then return end
        local id = target:GetID()
        if Public(id) and type(id) == "number" and id > 0 and id <= 2147483647 and id == math.floor(id) then return id end
    end

    D.FieldPath = KeyPath

    function D.ForgetPath(region, expected)
        if D.paths[region] ~= expected then return false end
        D.paths[region] = nil
        return true
    end

    function D.ForgetMiss(region)
        if type(D.paths[region]) == "number" then D.paths[region] = nil end
    end

    local function CachedPath(paths, now, f)
        local value = paths[f]
        if type(value) == "number" then
            if now < value then return false end
            paths[f] = nil
            return nil
        end
        return value
    end

    -- Resolve deterministic named fields, never enumeration ordinals or debug addresses.
    function D.Path(region, canInspect)
        if not CanRead(region) then return end
        local paths = D.paths
        local now = GetTime()
        local known = CachedPath(paths, now, region)
        if known ~= nil then return known or nil end
        local budget, visiting = {fields = 2048, checks = 64}, {}
        local function Valid(path, target)
            if budget.checks <= 0 then return end
            budget.checks = budget.checks - 1
            local ok, resolved, canonical = pcall(M.api.ResolvePath, path)
            if ok and Public(resolved) and resolved == target and Public(canonical) and type(canonical) == "string" then return canonical end
        end
        local function Named(object)
            local name = D.Name(object)
            if not name then return end
            local global = _G[name]
            if Public(global) and rawequal(global, object) then return Valid(KeyPath(name), object) end
        end
        local function Fields(object, prefix, target, level, seen)
            if level > 2 or budget.fields <= 0 or seen[object] or type(object) ~= "table" then return end
            seen[object] = true
            local keys = ObjectKeys(object, budget)
            for _, key in ipairs(keys) do
                local value = rawget(object, key)
                if Public(value) and value == target then
                    local path = Valid(prefix .. KeyPath(key), target)
                    if path then return path end
                end
            end
            for _, key in ipairs(keys) do
                local value = rawget(object, key)
                if Public(value) and type(value) == "table" and CanRead(value, true) then
                    local ok, isRegion = pcall(function() return type(value.GetObjectType) == "function" or type(value.GetName) == "function" end)
                    if ok and not isRegion then
                        local path = Fields(value, prefix .. KeyPath(key), target, level + 1, seen)
                        if path then return path end
                    end
                end
            end
        end
        local Find
        -- Find a reusable path within the lookup budget. Try direct names before
        -- walking ancestor fields. Cache misses briefly so later scans can retry.
        Find = function(target, depth)
            if depth > 16 or visiting[target] then return end
            local cached = CachedPath(paths, now, target)
            if cached ~= nil then return cached or nil end
            visiting[target] = true
            local managed = M.api.FramePathFor(target)
            local path = managed and type(managed) == "string" and Valid(managed, target) or nil
            path = path or Named(target)
            local catalogPath = not path and D.Catalog()[target]
            if not path and catalogPath then path = Valid(catalogPath, target) end
            local owner, ancestors = target, {}
            for distance = 1, 16 do
                if path or budget.fields <= 0 or budget.checks <= 0 then break end
                local ok, parent = pcall(function() return owner:GetParent() end)
                if not ok or not Public(parent) or not parent or ancestors[parent] or not canInspect(parent, true) then break end
                ancestors[parent], owner = true, parent
                local prefix = Find(owner, depth + 1)
                if prefix then
                    path = Fields(owner, prefix, target, 0, {})
                    if not path and distance == 1 then
                        local valid, id = pcall(ChildID, target)
                        if valid and id then path = Valid(prefix .. ":ChildByID(" .. id .. ")", target) end
                    end
                end
            end
            visiting[target] = nil
            paths[target] = path or (now + lifetime)
            return path
        end
        local ok, path = pcall(Find, region, 0)
        return ok and path or nil
    end
end
