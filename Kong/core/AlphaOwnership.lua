-- Capture frame alpha and restore it when Kong releases control.
local _, addon = ...
local ownership = {}
addon.AlphaOwnership = ownership
local records = setmetatable({}, {__mode = "k"})
local IsSecret = addon.Conditions.IsSecretValue
local access = addon.RegionAccess
-- Only opted-in roots are tracked. The shared hook outlives profile changes.
local overrides = {}

local function Read(region)
    local ok, value = pcall(region.GetAlpha, region)
    if ok and not IsSecret(value) and type(value) == "number" and value == value then
        return value
    end
end

-- Secure post-hooks run inside SetAlpha. Keep the guard through errors
-- and nested writes, including the native Secret curve sink.
function ownership.Write(region, value)
    local record = records[region]
    if not record then return pcall(region.SetAlpha, region, value) end
    local previous = record.writing
    record.writing = true
    local ok, err = pcall(region.SetAlpha, region, value)
    record.writing = previous
    return ok, err
end

function ownership.External(region, value)
    local record = records[region]
    if not record or record.writing then return false end
    if not IsSecret(value) and type(value) == "number" then record.base = value end
    return true, record.applied
end

function ownership.Has(region) return records[region] ~= nil end

function ownership.Capture(region, knownAlpha)
    if records[region] then return end
    records[region] = {base = Read(region) or knownAlpha}
end

function ownership.NeedsRestore(region)
    local record = records[region]
    return record and record.written
end

-- Readback can land on either side of a half-byte boundary. Allow 0.2
-- percentage points once, measured against the request, never a rounded copy.
-- The extra epsilon only covers subtraction at the inclusive boundary.
function ownership.SameAlpha(current, requested)
    if IsSecret(current) or IsSecret(requested)
        or type(current) ~= "number" or type(requested) ~= "number" then return false end
    return math.abs(current - requested) <= .002 + 1e-12
end

-- A near match preserves ownership but must not stop motion short of
-- its endpoint. Call only with public numbers after the read guards.
function ownership.AtTarget(current, target)
    if target == 0 or target == 1 then return current == target end
    return math.abs(current - target) <= .000001
        or math.abs(current - math.floor(target * 255 + .5) / 255) <= .000001
end

function ownership.Observe(region, value)
    local record = records[region]
    if not record or IsSecret(value) or type(value) ~= "number" then return end
    if not record.written or (record.applied ~= nil and not ownership.SameAlpha(value, record.applied)) then
        -- A public change relinquishes ownership until our next write.
        -- MarkSecret keeps written=true with no comparable public value.
        if record.written then record.displaced = true end
        record.base = value
        record.applied, record.written = nil, false
    end
end

function ownership.Matches(region, value)
    local record = records[region]
    return record ~= nil and record.applied == value
end

function ownership.Record(region, value)
    local record = records[region]
    if record then record.applied, record.written = value, true end
end

function ownership.MarkSecret(region)
    ownership.Record(region, nil)
end

function ownership.RestoreValue(region)
    local record = records[region]
    -- A pre-existing secret alpha cannot be saved or reconstructed by Lua.
    -- Use a neutral public alpha only when no readable baseline was available.
    return record and record.base or 1
end

-- Read-only snapshot. Never expose a protected alpha or the live ownership table.
function ownership.Inspect(region)
    local record = records[region]
    if record then return record.applied, record.displaced, record.base end
end

function ownership.Forget(region)
    records[region] = nil
end

function ownership.OverrideEnabled(record)
    return record and record.detailsOverrideAlpha == true
end

local function CanOverride(root, record)
    -- Always Hidden suspends rules but still owns local alpha. Never acquire
    -- ownership for a native range owner or an inactive layout.
    return ownership.OverrideEnabled(record) and addon.FrameRuntime.ShouldManageAlpha(record, root)
        and (record.justHide or addon.FrameRuntime.Managed(root))
end

-- Reassert the last displayed step without starting a new fade. A gate
-- owns both branches, so redraw without reading its result. External needs
-- existing alpha ownership; following a parent alone does not acquire it.
function ownership.OnOverrideAlpha(root, value)
    if not overrides[root] then return end
    local record = Kong_Frames[root]
    if not CanOverride(root, record) or not access.CanRead(root) then return end
    local external, alpha = ownership.External(root, value)
    if not external then return end
    if addon.SecretAlpha.IsActive(root) and not addon.UsesPreviewAlpha(root) then addon.SecretAlpha.Redraw(root)
    elseif alpha then addon.Visibility.SetAlphaOrRetry(root, alpha) end
end

local function TrackOverride(root, watch)
    local record = Kong_Frames[root]
    if not ownership.OverrideEnabled(record) then
        overrides[root] = nil
        return
    end
    -- Track disabled or temporarily unreadable opted-in frames for the next
    -- relationship sync, but only install once alpha management is applicable.
    overrides[root] = true
    if addon.FrameRuntime.ShouldManageAlpha(record, root) and access.CanRead(root) then
        watch(root)
    end
end

-- WindowParts supplies the same per-region registration used by linked
-- parts. A change of owner must never install a second SetAlpha callback.
function ownership.SyncOverrides(edited, watch)
    if edited then
        TrackOverride(edited, watch)
    else
        for region in pairs(overrides) do TrackOverride(region, watch) end
    end
end

function ownership.ResetOverrides()
    for region in pairs(overrides) do overrides[region] = nil end
end
