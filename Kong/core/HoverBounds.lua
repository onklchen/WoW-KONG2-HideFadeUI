-- Read the top focus once for normal hover and all passive hit tests.
-- nil means open space. false means that the sample cannot authorize a hit.
local _, addon = ...
local Bounds = {}
addon.HoverBounds = Bounds
local secret = addon.Conditions.IsSecretValue
local readable = addon.RegionAccess.CanRead

local function TopFocus()
    local focus
    if type(GetMouseFoci) == "function" then
        local list = GetMouseFoci()
        if secret(list) or type(list) ~= "table" then return false end
        if issecrettable and issecrettable(list) then return false end
        if canaccesstable and not canaccesstable(list) then return false end
        focus = list[1]
        if not secret(focus) and focus == nil and next(list) ~= nil then return false end
    elseif type(GetMouseFocus) == "function" then
        focus = GetMouseFocus()
    else
        return false
    end
    if secret(focus) then return false end
    if focus == nil or readable(focus) then return focus end
    return false
end

function Bounds.Focus()
    local ok, focus = pcall(TopFocus)
    if ok then return focus end
    return false
end

-- Scratch space lasts only for the current poll. Follow real parents, not
-- linked fade owners. A common ancestor does not make two siblings related.
local ancestors
local function Walk(region, target)
    for i = 1, 48 do
        if secret(region) then return false end
        if region == nil or rawequal(region, UIParent) or rawequal(region, WorldFrame) then
            return target == nil
        end
        if not readable(region) then return false end
        if target then
            if rawequal(region, target) then return true end
        else
            if ancestors[region] then return false end
            ancestors[region] = true
        end
        region = region:GetParent()
    end
    return false
end

-- Defer even the shared parent walk until a rectangle actually hits.
-- A failed walk rejects every candidate in this sample.
local validFocus
local function Prepare(focus)
    ancestors = ancestors or {}
    local ok, valid = pcall(Walk, focus)
    validFocus = ok and valid == true
end

function Bounds.Finish()
    if validFocus ~= nil then
        wipe(ancestors)
        validFocus = nil
    end
end

local function Visible(region)
    local visible = region:IsVisible()
    return not secret(visible) and visible == true
end

local function Eligible(region, focus)
    if addon.NativeVisibility.Active(region) then
        region = addon.NativeVisibility.Surface(region)
        if not region then return false end
    elseif not readable(region) or not Visible(region) then
        return false
    end
    return not focus or ancestors[region] == true or Walk(region, focus)
end

function Bounds.Allowed(region, focus)
    if focus then
        if validFocus == nil then Prepare(focus) end
        if not validFocus then return false end
    end
    local ok, allowed = pcall(Eligible, region, focus)
    return ok and allowed
end

local function Finite(n)
    return not secret(n) and type(n) == "number" and n > -math.huge and n < math.huge
end

-- Project the local frame rectangle into the same normalized UIParent
-- coordinates as free areas. Padding is already in UIParent units.
local function Measure(region, padding, space)
    if not readable(region) then return end
    local x, y, w, h = region:GetRect()
    if not (Finite(x) and Finite(y) and Finite(w) and Finite(h)) or w <= 0 or h <= 0 then return end
    local owner = region
    if not region.GetEffectiveScale then
        owner = region:GetParent()
        if not readable(owner) then return end
    end
    local scale = owner:GetEffectiveScale()
    if not Finite(scale) or scale <= 0 then return end
    local ratio = scale / space.scale
    return {
        x = (x * ratio - space.x - padding) / space.w,
        y = (y * ratio - space.y - padding) / space.h,
        w = (w * ratio + 2 * padding) / space.w,
        h = (h * ratio + 2 * padding) / space.h,
    }
end

local function Rectangle(region, padding, space)
    local ok, rect = pcall(Measure, region, padding, space)
    if ok then return rect end
end

-- Keep the two wings separate so the gap cannot activate the bar.
local function Wing(part, padding, space)
    if not readable(part) or Kong_Frames[part] then return end
    local rect = Rectangle(part, padding, space)
    if rect then rect.part = part end
    return rect
end

local function Wings(region, source, space)
    local left, right
    if rawequal(region, _G.MainActionBar) then
        local caps = region.EndCaps
        if not readable(caps) then return end
        left, right = caps.LeftEndCap, caps.RightEndCap
    elseif addon.Client.isClassicEra and rawequal(region, _G.MainMenuBar) then
        left, right = _G.MainMenuBarLeftEndCap, _G.MainMenuBarRightEndCap
    else
        return
    end
    source.left = Wing(left, source.padding, space)
    source.right = Wing(right, source.padding, space)
end

function Bounds.Capture(region, source, space)
    source.left, source.right = nil, nil
    local surface = addon.NativeVisibility.Geometry(region)
    source.rect = Rectangle(surface, source.padding, space)
    if readable(region) then pcall(Wings, region, source, space) end
    return source.rect ~= nil
end

local function Inside(rect, x, y)
    return x >= rect.x and x <= rect.x + rect.w and y >= rect.y and y <= rect.y + rect.h
end
Bounds.Inside = Inside

local function WingHit(rect, x, y)
    if not rect or not Inside(rect, x, y) or not readable(rect.part) then return false end
    local ok, visible = pcall(Visible, rect.part)
    return ok and visible
end

function Bounds.Hit(source, x, y)
    if source.rect and Inside(source.rect, x, y) then return true end
    if source.left or source.right then
        return WingHit(source.left, x, y) or WingHit(source.right, x, y)
    end
    return false
end
