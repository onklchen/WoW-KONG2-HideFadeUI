-- Frame Relationships
do
    -- Track parent and child links, layout boundaries and native range state.
    local _, addon = ...
    local Access, Path = addon.RegionAccess, addon.FramePath
    local IsSecret = addon.Conditions.IsSecretValue
    local R = {blocked = {}, boundary = {}, pair = {}, followers = {},
        rangeMembers = setmetatable({}, {__mode = "k"}), native = setmetatable({}, {__mode = "k"})}
    addon.FrameRelationships = R

    local pairsByName = {
        {parentName = "PlayerFrame", childName = "PetFrame", option = "independentPet"},
        {parentName = "TargetFrame", childName = "TargetFrameToT", option = "independentToT"},
    }
    R.pairsByName = pairsByName
    local options = {PlayerFrame = "independentPet", TargetFrame = "independentToT", PartyFrame = "linkPartyLayouts"}
    local byPath, identities = {}, {}
    for name, option in pairs(options) do byPath[Path.Key(name)] = option end

    -- Features know which live objects and unresolved paths share an option.
    -- Identity takes precedence over the existing global name fallback.
    function R.RegisterOption(option, matches, paths)
        identities[option] = matches
        for _, path in ipairs(paths) do
            options[path], byPath[Path.Key(path)] = option, option
        end
    end

    local groupPaths = {}
    for _, name in ipairs({"PartyFrame", "CompactPartyFrame", "CompactRaidFrameContainer"}) do
        groupPaths[Path.Key(name)] = true
    end
    local detached = setmetatable({}, {__mode = "k"})

    local function Read(region, method)
        if not Access.CanRead(region) then return end
        local ok, value = pcall(function() return region[method](region) end)
        if ok and not IsSecret(value) then return value end
    end

    function R.Option(region, path)
        if Access.CanRead(region) then
            for option, matches in pairs(identities) do
                if matches(region) then return option end
            end
            local name = Read(region, "GetName")
            if type(name) == "string" and rawequal(_G[name], region) then
                return options[name] or addon.WindowParts.Option(name)
            end
            return
        end
        if type(path) ~= "string" then return end
        local key = Path.Key(path)
        if key then return byPath[key] or addon.WindowParts.Option(key:match('^%["(%w+)"%]$')) end
    end

    local function Global(name)
        local region = _G[name]
        if Access.CanRead(region) then return region end
        return nil -- A final argument to rawequal must produce exactly one value.
    end

    function R.Detach(region)
        local current = Read(region, "IsIgnoringParentAlpha")
        if type(current) ~= "boolean" then return false end
        if current then return true end
        if not pcall(region.SetIgnoreParentAlpha, region, true) then return false end
        detached[region] = true
        return true
    end

    function R.Release(region)
        if not detached[region] then return true end
        local current = Read(region, "IsIgnoringParentAlpha")
        if current == nil then return false end
        if current and not pcall(region.SetIgnoreParentAlpha, region, false) then return false end
        detached[region] = nil
        return true
    end

    function R.ReleaseOrphans()
        for region in pairs(detached) do
            if not R.pair[region] then R.Release(region) end
        end
    end

    function R.Reset()
        for region in pairs(detached) do R.Release(region) end
        for _, pair in ipairs(pairsByName) do pair.mode = nil end
        for region in pairs(R.boundary) do R.boundary[region] = nil end
        for region in pairs(R.blocked) do R.blocked[region] = nil end
        for parent in pairs(R.followers) do R.followers[parent] = nil end
        for region in pairs(R.rangeMembers) do R.rangeMembers[region], R.native[region] = nil, nil end
    end

    function R.Bind(recheck)
        local changed
        for _, pair in ipairs(pairsByName) do
            local parent, rawChild = Global(pair.parentName), Global(pair.childName)
            local child = pair.child
            if recheck or pair.parent ~= parent or pair.rawChild ~= rawChild then
                child = rawChild
                if child and (not parent or not rawequal(Read(child, "GetParent"), parent)) then child = nil end
                pair.rawChild = rawChild
            end
            if pair.child ~= child or pair.parent ~= parent then
                changed = true
                if pair.child then R.pair[pair.child], R.boundary[pair.child] = nil, nil end
                if pair.parent then R.followers[pair.parent] = nil end
                pair.mode = nil
            end
            pair.parent, pair.child = parent, child
            if child and parent then R.pair[child] = pair end
        end
        R.party, R.compact = Global("PartyFrame"), Global("CompactPartyFrame")
        R.ReleaseOrphans()
        return changed
    end

    function R.WatchesLayout(settings)
        local party = R.party and settings[R.party]
        return (party and party.linkPartyLayouts ~= nil) or next(R.rangeMembers) ~= nil
    end

    function R.WatchesRelations(settings)
        if R.WatchesLayout(settings) then return true end
        for _, pair in ipairs(pairsByName) do
            if pair.parent and settings[pair.parent] then return true end
        end
    end

    function R.CompactShown()
        return Read(R.compact, "IsShown") == true
    end

    function R.PublicAlpha(region)
        local alpha = Read(region, "GetEffectiveAlpha")
        if type(alpha) == "number" then return alpha end
    end

    function R.WasIndependent(region)
        return not detached[region] and Read(region, "IsIgnoringParentAlpha") == true
    end

    function R.IsGroupContainer(region, path)
        if region and (rawequal(region, R.party) or rawequal(region, R.compact)
            or rawequal(region, Global("CompactRaidFrameContainer"))) then return true end
        return type(path) == "string" and groupPaths[Path.Key(path)] == true
    end

    function R.NativeRange(region)
        if not Access.CanRead(region) then return end
        local compact, raid = R.compact or Global("CompactPartyFrame"), Global("CompactRaidFrameContainer")
        if region == compact or region == raid then return end
        local ok, usesRange = pcall(function()
            local settings = region.optionTable
            if IsSecret(settings) or type(settings) ~= "table" then return end
            local fade = settings.fadeOutOfRange
            if not IsSecret(fade) and type(fade) == "boolean" then return fade end
        end)
        if not ok or usesRange == nil then return end
        local parent = Read(region, "GetParent")
        for _ = 1, 16 do
            if not parent or parent == UIParent then return end
            if parent == compact or parent == raid then return usesRange end
            parent = Read(parent, "GetParent")
        end
    end

    function R.UpdateNativeRange(region)
        local old = R.native[region]
        local usesRange = R.NativeRange(region)
        if usesRange == nil and R.rangeMembers[region] then return false end
        R.rangeMembers[region] = usesRange ~= nil and true or nil
        R.native[region] = usesRange == true and true or nil
        return old ~= R.native[region]
    end
end

-- Frame Features
do
    -- Optional frame behavior follows committed ownership. Each feature chooses
    -- at most one eligible owner without walking the entire frame registry.
    local _, A = ...
    local features, registered = {}, {}
    A.FrameFeatures = features

    function features.Register(key, applies, enable, disable, discover)
        registered[key] = {applies = applies, enable = enable, disable = disable, discover = discover}
    end

    -- The shared focus walk has one optional group of linked parts.
    -- It can be waiting for late members without needing a mouse driver.
    function features.DiscoverMembers(layoutOnly)
        if features.hoverGroup then features.hoverGroup.Discover(layoutOnly) end
    end

    local function SyncOwners()
        for key, feature in pairs(registered) do
            local region = feature.applies(key)
            if region ~= feature.owner then
                if feature.owner then feature.disable(key) end
                feature.owner = region
                if region then feature.enable(region, key) end
            end
        end
    end

    -- Reserve feature-owned objects before the first capture and when
    -- Blizzard replaces a layout. No iteration over registered frames.
    function features.Discover(refresh)
        local changed
        for _, feature in pairs(registered) do
            if feature.discover and feature.discover() then changed = true end
        end
        if features.retryMembers then features.retryMembers() end
        if changed and refresh then SyncOwners() end
    end

    function features.Sync()
        features.Discover()
        SyncOwners()
    end

    function features.Reset()
        for key, feature in pairs(registered) do
            if feature.owner then
                feature.owner = nil
                feature.disable(key)
            end
        end
    end
end
