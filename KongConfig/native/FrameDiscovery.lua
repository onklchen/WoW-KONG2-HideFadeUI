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
