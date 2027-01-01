-- Mouseover groups store resolved frame handles only at runtime. A pending
-- member is represented by true; no hover counters are needed.
-- SavedVariables retain the legacy name -> frame-index -> 0 format.
local _, addon = ...
local groups = {}
addon.GroupRuntime = groups
local IsSecretValue = addon.Conditions.IsSecretValue

local savedGroups
local activeGroups = {}
local savedAreas, activeAreas
local candidates, hovered = {}, {}
local frameCandidates, hoveredFrames = {}, {}
local Bounds = addon.HoverBounds
local observesMember
local lastX, lastY, lastTop
local space, retryAt

local function ReadableNumber(value)
    return not IsSecretValue(value) and type(value) == "number"
        and value > -math.huge and value < math.huge
end

function groups.CleanArea(rect)
    if IsSecretValue(rect) or type(rect) ~= "table" then return nil end
    local x, y, w, h = rect.x, rect.y, rect.w, rect.h
    if not (ReadableNumber(x) and ReadableNumber(y) and ReadableNumber(w) and ReadableNumber(h)
        and x >= 0 and y >= 0 and x < 1 and y < 1 and w > 0 and h > 0
        and x + w <= 1.000001 and y + h <= 1.000001) then return nil end
    return {x = x, y = y, w = math.min(w, 1 - x), h = math.min(h, 1 - y)}
end

-- The presence of the table opts in, including zero padding. Earlier
-- snapshots supply only their padding. Their screen coordinates expire.
function groups.CleanFrameArea(area)
    if IsSecretValue(area) or type(area) ~= "table" then return nil end
    local padding = area.padding
    if IsSecretValue(padding) or (padding ~= nil and (not ReadableNumber(padding) or padding < 0)) then return nil end
    for key in pairs(area) do
        if key ~= "padding" then
            if not groups.CleanArea(area) then return nil end
            break
        end
    end
    return {padding = padding}
end

-- Group coordinates are fractions of the screen. One tick is 0.1 percentage points.
-- Frame padding is independent of the group editor grid.
local function Ticks(value)
    return math.floor(value * 1000 + .5)
end

function groups.RoundGroupArea(rect)
    local w, h = math.max(1, Ticks(rect.w)), math.max(1, Ticks(rect.h))
    rect.x = math.min(Ticks(rect.x), 1000 - w) / 1000
    rect.y = math.min(Ticks(rect.y), 1000 - h) / 1000
    rect.w, rect.h = w / 1000, h / 1000
    return rect
end

local function CleanAreas(areas)
    if type(areas) ~= "table" then return nil end
    local clean = {}
    for slot, rect in pairs(areas) do
        if type(slot) ~= "number" or slot < 1 or slot > #areas or slot % 1 ~= 0 then return nil end
        clean[slot] = groups.CleanArea(rect)
        if not clean[slot] then return nil end
        groups.RoundGroupArea(clean[slot])
    end
    for i = 1, #areas do if not clean[i] then return nil end end
    return clean
end

-- Only the rule source is shared. Each installation gets detached triggers
-- and keeps the original frame record for editing and profile exchange.
local sources
local function CheckSource(source)
    assert(type(source) == "table" and type(source.enabled) == "boolean"
        and (source.force == nil or type(source.force) == "boolean"), "Invalid group visibility")
    addon.RecordValidation.Record(source.record)
    assert(not source.record.followGroup, "Groups cannot follow another group")
end

function groups.SourceState(name)
    local source = sources and sources[name]
    if source then return source.enabled, source.force, source.record.mouseoverEnabled end
end

function groups.Source(name)
    return addon.ProfileData.Copy(sources and sources[name])
end

function groups.Resolve(record, path, names)
    local id = record.followGroup
    if not id then return record end
    local member = activeGroups[id] and activeGroups[id][path]
    if names then
        member = false
        for _, name in ipairs(names) do if name == id then member = true; break end end
    end
    if not member then
        local detached = addon.ProfileData.Copy(record)
        detached.followGroup = nil
        return detached
    end
    local source = sources and sources[id]
    if record.justHide or not source or not source.enabled then return record end
    local result = {}
    for key, value in pairs(record) do
        if type(key) ~= "number" then result[key] = value end
    end
    local rules = source.record
    result.mouseoverEnabled, result.TriggerDefaults = rules.mouseoverEnabled, rules.TriggerDefaults
    for i, trigger in ipairs(rules) do result[i] = trigger end
    return result, record
end

function groups.Load(saved, areas, visibility)
    savedGroups = saved
    savedAreas = type(areas) == "table" and areas or {}
    activeGroups, activeAreas = {}, {}
    local invalid = 0
    for name, entries in pairs(saved) do
        if type(name) == "string" and type(entries) == "table" then
            local active = {}
            for frameKey in pairs(entries) do
                if type(frameKey) == "string" then active[frameKey] = true end
            end
            activeGroups[name] = active
        else
            invalid = invalid + 1
        end
    end
    sources = {}
    if type(visibility) == "table" then
        for name, source in pairs(visibility) do
            if type(name) == "string" and pcall(CheckSource, source) then sources[name] = source
            else invalid = invalid + 1 end
        end
    end
    for name, rectangles in pairs(savedAreas) do
        if type(name) == "string" and (saved[name] == nil or type(saved[name]) == "table") then
            local clean = CleanAreas(rectangles)
            if clean then
                activeAreas[name] = clean
                for slot, area in ipairs(clean) do
                    local saved = rectangles[slot]
                    saved.x, saved.y, saved.w, saved.h = area.x, area.y, area.w, area.h
                end
            else
                invalid = invalid + 1
            end
        else
            invalid = invalid + 1
        end
    end
    return invalid
end

--- A missing key requests all groups.
---@param frameKey? KongFrameKey
---@return string[] names
function groups.Names(frameKey)
    local names = {}
    for name, active in pairs(activeGroups) do
        if frameKey == nil or active[frameKey] ~= nil then names[#names + 1] = name end
    end
    if frameKey == nil then
        for name in pairs(sources or {}) do
            if not activeGroups[name] and not activeAreas[name] then names[#names + 1] = name end
        end
        for name in pairs(activeAreas or {}) do
            if not activeGroups[name] then names[#names + 1] = name end
        end
    end
    table.sort(names)
    return names
end

local function CanUse(name)
    return savedGroups and (savedGroups[name] == nil or type(savedGroups[name]) == "table")
end

function groups.ValidateName(name)
    -- Stored group keys must remain usable even if they predate the input rules.
    if not IsSecretValue(name) and type(name) == "string" and savedGroups
        and (type(savedGroups[name]) == "table" or activeAreas[name]) then return name end
    local trimmed, reason = addon.ProfileData.ValidateNewName(name, "group")
    if not trimmed then return nil, reason end
    if savedGroups and not CanUse(trimmed) then
        return nil, "Mouseover group has invalid saved data: " .. trimmed
    end
    return trimmed
end

---@param names string[]
---@return string[]|nil validated
---@return string|nil reason
---@return integer|nil invalidIndex
function groups.ValidateNames(names)
    if type(names) ~= "table" then return nil, "Mouseover groups must be a list." end
    local validated, count, last = {}, 0, 0
    for index, name in pairs(names) do
        if type(index) ~= "number" or index < 1 or index == math.huge or index ~= math.floor(index) then
            return nil, "Mouseover groups must form a contiguous list."
        end
        local valid, reason = groups.ValidateName(name)
        if not valid then return nil, reason, index end
        validated[index] = valid
        count, last = count + 1, math.max(last, index)
    end
    if count ~= last then return nil, "Mouseover groups must form a contiguous list." end
    return validated
end

function groups.Add(frameKey, region, name)
    if frameKey == nil or not CanUse(name) then return false end
    local saved = savedGroups[name]
    if not saved then
        saved = {}
        savedGroups[name] = saved
    end
    local active = activeGroups[name]
    if not active then
        active = {}
        activeGroups[name] = active
    end
    if active[frameKey] == nil then
        active[frameKey] = region
        saved[frameKey] = 0
        return true
    end
end

function groups.Remove(frameKey, name)
    local active = activeGroups[name]
    if not active or active[frameKey] == nil then return end
    active[frameKey] = nil
    local saved = savedGroups[name]
    if saved then
        saved[frameKey] = nil
        if not next(saved) then savedGroups[name] = nil end
    end
    if not next(active) then activeGroups[name] = nil end
    return true
end

--- Use true for a pending member without a region.
---@param frameKey KongFrameKey|nil
---@param region KongRegion|true
---@param names? string[] # Nil preserves memberships. An empty list clears them.
function groups.SetMemberships(frameKey, region, names)
    if frameKey == nil or names == nil then return end
    local keep = {}
    for _, name in ipairs(names) do
        keep[name] = true
        groups.Add(frameKey, region, name)
    end
    for _, name in ipairs(groups.Names(frameKey)) do
        if not keep[name] then groups.Remove(frameKey, name) end
    end
end

-- A frame change can touch the old and new paths, including groups that
-- cease to exist when their last member leaves. Keep other members intact.
local function CapturePath(frameKey)
    if frameKey == nil then return end
    local snapshot = {index = frameKey, saved = {}, active = {}}
    for name, members in pairs(savedGroups) do
        if type(members) == "table" then snapshot.saved[name] = members[frameKey] end
    end
    for name, members in pairs(activeGroups) do snapshot.active[name] = members[frameKey] end
    return snapshot
end

function groups.CaptureMemberships(frameKey, destination)
    local backup = {}
    if frameKey ~= nil then backup[1] = CapturePath(frameKey) end
    if destination ~= nil and destination ~= frameKey then backup[#backup + 1] = CapturePath(destination) end
    return backup
end

local function RestorePath(registry, frameKey, values)
    for name, members in pairs(registry) do
        if type(members) == "table" and members[frameKey] ~= nil and values[name] == nil then
            members[frameKey] = nil
            if not next(members) then registry[name] = nil end
        end
    end
    for name, value in pairs(values) do
        if not registry[name] then registry[name] = {} end
        registry[name][frameKey] = value
    end
end

function groups.RestoreMemberships(backup)
    for _, path in ipairs(backup) do
        RestorePath(savedGroups, path.index, path.saved)
        RestorePath(activeGroups, path.index, path.active)
    end
end

function groups.RemoveFrame(frameKey)
    local names = {}
    for name, active in pairs(activeGroups) do
        if active[frameKey] ~= nil then names[#names + 1] = name end
    end
    for _, name in ipairs(names) do groups.Remove(frameKey, name) end
end

function groups.Rename(frameKey, newFrameKey, region)
    if frameKey == newFrameKey then return end
    for name, active in pairs(activeGroups) do
        if active[frameKey] ~= nil then
            active[frameKey] = nil
            active[newFrameKey] = region
            local saved = savedGroups[name]
            if saved then
                saved[newFrameKey] = saved[frameKey]
                saved[frameKey] = nil
            end
        end
    end
end

function groups.FrameLoaded(frameKey, region)
    for _, active in pairs(activeGroups) do
        if active[frameKey] ~= nil then active[frameKey] = region end
    end
end

-- Visit direct members of every group containing index. The caller builds a
-- set, so overlapping groups do not trigger duplicate transitions. In
-- particular, members do not recursively activate their other groups.
function groups.ForEachMember(frameKey, callback)
    for _, active in pairs(activeGroups) do
        if active[frameKey] ~= nil then
            for _, member in pairs(active) do
                if member ~= true then callback(member) end
            end
        end
    end
end

function groups.Areas(name)
    return addon.ProfileData.Copy(activeAreas and activeAreas[name] or {})
end

function groups.ValidateDetails(changes)
    if type(changes) ~= "table" then return nil, "Missing Mouseover Groups" end
    local validated, targets = {}, {}
    for key, change in pairs(changes) do
        local origin, reason = groups.ValidateName(key)
        if not origin or origin ~= key then return nil, reason or "Invalid original group name" end
        if change == false then
            validated[key] = false
        else
            if type(change) ~= "table" then return nil, "Invalid Mouseover Group" end
            local name, message = groups.ValidateName(change.name)
            if not name then return nil, message end
            if targets[name] or (name ~= key and (savedGroups[name] ~= nil or savedAreas[name] ~= nil or sources[name] or changes[name] ~= nil)) then
                return nil, "Mouseover Group already exists: " .. name
            end
            local areas = CleanAreas(change.areas)
            if not areas then return nil, "Invalid Hover Area in " .. name end
            local source = change.visibility or sources[key]
            if source then
                local ok, problem = pcall(CheckSource, source)
                if not ok then return nil, tostring(problem) end
                local valid, failure = addon.FrameRuntime.ValidateSource(source.record, sources[key])
                if not valid then return nil, failure end
            end
            validated[key] = {name = name, areas = areas, visibility = addon.ProfileData.Copy(source)}
            targets[name] = true
        end
    end
    return validated
end

local function MoveGroup(registry, source, destination)
    local entries = registry[source]
    if not entries then return end
    local target = registry[destination]
    if target then
        -- A frame committed earlier in this Apply can have joined the new name.
        for frameKey, value in pairs(entries) do
            if target[frameKey] == nil then target[frameKey] = value end
        end
    else
        registry[destination] = entries
    end
    registry[source] = nil
end

-- Apply each source change through the frame transaction before moving keys.
-- Restore earlier installations if a later follower cannot be reconfigured.
local function Reinstall(changes, apply)
    local previous, installed, affected = {}, {}, {}
    for id, change in pairs(changes) do
        previous[id] = sources[id] or false
        sources[id] = change and change.visibility or nil
        local old, new = previous[id], sources[id]
        affected[id] = (old and old.enabled or new and new.enabled)
            and not (old and new and old.enabled == new.enabled and addon.ProfileData.Equal(old.record, new.record))
    end
    if not next(affected) then return true end
    for region, settings in pairs(Kong_Frames) do
        local id = settings.followGroup
        if id and affected[id] then
            local record, reason = addon.FrameRuntime.Export(region)
            local ok
            if record then ok, reason = apply(region, record) end
            if not ok then
                for key, value in pairs(previous) do sources[key] = value or nil end
                for target, backup in pairs(installed) do
                    if not apply(target, backup) then reason = "Incomplete group rollback: " .. tostring(reason) end
                end
                return false, reason
            end
            installed[region] = record
        end
    end
    return true
end

function groups.CommitSources(changes, profile, apply)
    local ok, reason = Reinstall(changes, apply)
    if not ok then return false, reason end
    for id, change in pairs(changes) do
        local name = change and change.name or nil
        if name ~= id then
            if name then sources[name] = sources[id] end
            sources[id] = nil
            for _, record in pairs(profile.Frames) do
                if type(record) == "table" and record.followGroup == id then
                    record.followGroup = name
                    local region = addon.FrameRegistry.FrameForRecord(record)
                    local live = region and Kong_Frames[region]
                    if live then
                        live.followGroup = name
                        if live._groupLocal then live._groupLocal.followGroup = name end
                    end
                end
            end
        end
    end
    profile.GroupVisibility = next(sources) and sources or nil
    return true
end

function groups.CommitDetails(validated)
    for origin, change in pairs(validated) do
        if not change or change.name ~= origin then addon.FrameRegistry.GroupChanged(savedGroups[origin]) end
        if not change then
            savedGroups[origin], activeGroups[origin] = nil, nil
            savedAreas[origin], activeAreas[origin] = nil, nil
        else
            local name = change.name
            if name ~= origin then
                MoveGroup(savedGroups, origin, name)
                MoveGroup(activeGroups, origin, name)
                savedAreas[origin], activeAreas[origin] = nil, nil
            end
            savedAreas[name], activeAreas[name] = change.areas, change.areas
        end
    end
    return savedAreas
end

local function HasReceiver(members, receives)
    for _, region in pairs(members) do
        if region ~= true and receives(region) then return true end
    end
    return false
end

local function GroupHasReceiver(frameKey, receives)
    for _, members in pairs(activeGroups) do
        if members[frameKey] and HasReceiver(members, receives) then return true end
    end
    return false
end

groups.HasHoverReceiver = GroupHasReceiver

-- Rebuild on focus demand changes. A passive source can remain eligible
-- through a receiving peer even with its own reveal rule disabled.
function groups.RebuildAreaCandidates(receives, frameSettings, observes)
    candidates, hovered, frameCandidates, hoveredFrames = {}, {}, {}, {}
    observesMember = observes
    groups.InvalidateAreaGeometry()
    for name, areas in pairs(activeAreas or {}) do
        local members = activeGroups[name]
        if members and #areas > 0 and HasReceiver(members, receives) then
            candidates[name] = areas
        end
    end
    for region, settings in pairs(frameSettings or {}) do
        local area = settings.mouseoverArea
        -- Native hiding removes ordinary focus. Reuse an exact rectangle
        -- when the user has not configured extra padding.
        if (area or addon.NativeVisibility.Active(region)) and observes(region) and (receives(region) or GroupHasReceiver(settings.index, receives)) then
            frameCandidates[region] = {padding = area and (area.padding or 10) or 0}
        end
    end
    -- false marks a group with member bounds but no free rectangles.
    -- A peer can authorize a hit for this group alone.
    if next(frameCandidates) then
        for name, members in pairs(activeGroups) do
            if not candidates[name] and HasReceiver(members, receives) then
                for _, member in pairs(members) do
                    if frameCandidates[member] then candidates[name] = false; break end
                end
            end
        end
    end
    return next(candidates) ~= nil or next(frameCandidates) ~= nil
end

function groups.InvalidateAreaGeometry()
    lastX, lastY, lastTop = nil, nil, nil
    space, retryAt = nil, nil
end

local getCursorPosition = GetCursorPosition

local function ReadCursorPosition()
    if not getCursorPosition then return end
    local ok, x, y = pcall(getCursorPosition)
    if not ok then return end
    if IsSecretValue(x) or IsSecretValue(y) or type(x) ~= "number" or type(y) ~= "number" then return end
    return x, y
end

local function CanHoverAreas()
    if type(IsCursorVisible) == "function" then
        local ok, visible = pcall(IsCursorVisible)
        return ok and not IsSecretValue(visible) and visible
    elseif type(IsUsingGamepad) == "function" then
        local ok, usingGamepad = pcall(IsUsingGamepad)
        return ok and not IsSecretValue(usingGamepad) and not usingGamepad
    end
    return true
end

-- Return the UIParent rectangle and scale used for area hit tests. Fall back
-- to individual measurements for unreadable geometry. Only a public nil
-- origin component may default to zero.
function groups.AreaSpace()
    if not addon.RegionAccess.CanRead(UIParent) then return end
    local left, bottom, width, height
    local scale = UIParent:GetEffectiveScale()
    if type(UIParent.GetRect) == "function" then
        left, bottom, width, height = UIParent:GetRect()
    end
    if ReadableNumber(left) and ReadableNumber(bottom) and ReadableNumber(width) and ReadableNumber(height) then
        if ReadableNumber(scale) and scale > 0 and width > 0 and height > 0 then return left, bottom, width, height, scale end
        return
    else
        width, height = UIParent:GetSize()
        left, bottom = UIParent:GetLeft(), UIParent:GetBottom()
        if not IsSecretValue(left) and left == nil then left = 0 end
        if not IsSecretValue(bottom) and bottom == nil then bottom = 0 end
    end
    if not (ReadableNumber(scale) and scale > 0 and ReadableNumber(width) and width > 0
        and ReadableNumber(height) and height > 0 and ReadableNumber(left) and ReadableNumber(bottom)) then return end
    return left, bottom, width, height, scale
end

-- Layout changes invalidate all projections. If a frame is still being
-- placed, allow one deferred retry on the existing driver, then stay idle.
local function UpdateAreaGeometry(now)
    local first = retryAt == nil
    local ok, left, bottom, width, height, scale = pcall(groups.AreaSpace)
    space, retryAt = nil, nil
    local missing = not ok or not scale
    if not missing then
        space = {x=left, y=bottom, w=width, h=height, scale=scale}
        for region, source in pairs(frameCandidates) do
            if not Bounds.Capture(region, source, space) then missing = true end
        end
    end
    if missing then retryAt = first and now + .25 or math.huge end
end

local function GroupAllowed(name, focus)
    for _, member in pairs(activeGroups[name]) do
        local source = frameCandidates[member]
        if source then
            -- A member outside its own bounds may authorize a peer or free area.
            if source.direct == nil then source.direct = Bounds.Allowed(member, focus) end
            if source.direct then return true end
        elseif member ~= true and observesMember(member) and Bounds.Allowed(member, focus) then
            return true
        end
    end
    return false
end

local function InsideGroup(areas, x, y)
    for _, rect in ipairs(areas) do
        if Bounds.Inside(rect, x, y) then return true end
    end
    return false
end

-- A peer's ancestor can be the top focus over a passive member. A hit
-- through that peer must not propagate into the member's other groups.
local function PeerHit(name)
    for _, member in pairs(activeGroups[name]) do
        local source = frameCandidates[member]
        if source and source.hit and not source.direct and Bounds.Allowed(member, nil) then return true end
    end
    return false
end

local function SetHit(hits, key, inside)
    if inside == (hits[key] == true) then return false end
    hits[key] = inside and true or nil
    return true
end

-- Test each rectangle once. Only geometric hits need a visibility and
-- ancestry check. Keep peer authorization local to its own group.
local function EvaluateAreas(x, y, focus)
    local changed = false
    for region, source in pairs(frameCandidates) do
        source.direct = nil
        source.hit = Bounds.Hit(source, x, y)
        if source.hit then source.direct = Bounds.Allowed(region, focus) end
        if SetHit(hoveredFrames, region, source.direct == true) then changed = true end
    end
    for name, areas in pairs(candidates) do
        local hit = areas and InsideGroup(areas, x, y)
        if not hit and focus then hit = PeerHit(name) end
        local inside = hit and GroupAllowed(name, focus)
        if SetHit(hovered, name, inside) then changed = true end
    end
    return changed
end

local function ClearHits()
    local hadHits = next(hovered) ~= nil or next(hoveredFrames) ~= nil
    wipe(hovered)
    wipe(hoveredFrames)
    lastX, lastY, lastTop = nil, nil, nil
    return hadHits
end

-- Input changes and explicit invalidation drive all area work. A focus
-- change alone must re-evaluate obstructions under a stationary cursor.
function groups.PollAreas(tickTime, top, force)
    if IsSecretValue(top) or top == false or not CanHoverAreas() then return ClearHits() end
    local x, y = ReadCursorPosition()
    if not x then return ClearHits() end
    local now = tickTime or GetTime()
    if (not space and not retryAt) or (retryAt and now >= retryAt) then
        UpdateAreaGeometry(now)
    elseif not force and x == lastX and y == lastY and rawequal(top, lastTop) then
        return false
    end
    if not space then return ClearHits() end
    lastX, lastY, lastTop = x, y, top
    local focus = top
    if rawequal(top, WorldFrame) or rawequal(top, UIParent) then focus = nil end
    local changed = EvaluateAreas((x / space.scale - space.x) / space.w,
        (y / space.scale - space.y) / space.h, focus)
    Bounds.Finish()
    return changed
end

function groups.ForEachHoveredAreaMember(callback)
    for name in pairs(hovered) do
        for _, region in pairs(activeGroups[name]) do
            if region ~= true then callback(region) end
        end
    end
end

-- Direct hits exclude visibility inherited from a group or a peer.
function groups.FrameAreaHovered(region)
    return hoveredFrames[region] == true
end

function groups.ForEachHoveredFrameArea(callback)
    for region in pairs(hoveredFrames) do callback(region) end
end

function groups.Unload()
    sources = nil
    savedGroups, savedAreas, activeAreas = nil, nil, nil
    activeGroups, candidates, hovered = {}, {}, {}
    frameCandidates, hoveredFrames = {}, {}
    observesMember = nil
    groups.InvalidateAreaGeometry()
end
