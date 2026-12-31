-- Manage tooltip and overlay layers during frame selection.
local _, UI = ...
local M, W = UI.Model, UI.Controls
local secret, readable = M.lib.IsSecretValue, M.api.CanReadRegion
local L = {}
UI.PickerLayers = L

-- Only suppress actual tooltip widgets. A TOOLTIP strata alone is not evidence.
local tips
local names = {
    "GameTooltip", "LibDBIconTooltip", "ShoppingTooltip1", "ShoppingTooltip2",
    "ShoppingTooltip3", "ItemRefTooltip", "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2",
    "EmbeddedItemTooltip", "GameTooltipShoppingTooltip1", "GameTooltipShoppingTooltip2",
}

local function Silence(tip)
    local alpha = tip:GetAlpha()
    if secret(alpha) or type(alpha) ~= "number" or not (alpha >= 0 and alpha <= 1) then return end
    if alpha ~= 0 then
        tips[tip] = alpha
        tip:SetAlpha(0)
    elseif tips[tip] == nil then
        tips[tip] = 0
    end
end

-- Called inside the protected ancestor walk, including for explicit menu items.
function L.IsTooltip(frame)
    if tips and tips[frame] ~= nil then return true end
    if not frame.IsObjectType then return false end
    local isTip = frame:IsObjectType("GameTooltip")
    if secret(isTip) or not isTip then return false end
    if tips and not frame.kongConfigOwned then pcall(Silence, frame) end
    return true
end

function L.UpdateTips()
    if not tips then return end
    for _, name in ipairs(names) do
        local tip = _G[name]
        if not secret(tip) and tip and tips[tip] == nil and readable(tip) then
            pcall(L.IsTooltip, tip)
        end
    end
    for tip in pairs(tips) do
        if readable(tip) then pcall(Silence, tip) end
    end
end

-- Show/SetAction/SetBagItem can reset alpha on an existing tooltip.
-- Keep this pass independent of stack collection and path resolution.
local function Guard(tip)
    local shown = tip:IsShown()
    if not secret(shown) and shown then Silence(tip) end
end

function L.KeepTipsSilent()
    if not tips then return end
    for tip in pairs(tips) do pcall(Guard, tip) end
end

function L.Start()
    tips = {}
    L.UpdateTips()
end

local function Restore(tip, previous)
    local alpha = tip:GetAlpha()
    if not secret(alpha) and alpha == 0 and previous > 0 then tip:SetAlpha(previous) end
end

function L.Stop()
    L.Reset()
    local saved = tips
    tips = nil
    for tip, alpha in pairs(saved or {}) do
        if readable(tip) then pcall(Restore, tip, alpha) end
    end
end

local root, depth, steps = nil, 0, {}
local branch, hint, ghost
local outlines = {}
function L.Pause()
    if hint then hint:Hide() end
    for _, f in ipairs(outlines) do f:SetScript("OnUpdate", nil); f:Hide() end
    if ghost then ghost:SetScript("OnUpdate", nil); ghost:Hide() end
end

function L.Reset()
    UI.Picker.mapSession = nil
    branch = nil
    root, depth, steps = nil, 0, {}
    L.Pause()
    if hint then
        hint.title:SetText("")
        hint.note:SetText("")
        hint.caption, hint.depth, hint.leftSide, hint.above = nil, nil, nil, nil
    end
end

local function Descends(frame, owner)
    for i = 1, 64 do
        if not readable(frame) then break end
        if frame == owner then return true end
        frame = frame:GetParent()
        if secret(frame) or not frame or frame == UIParent then break end
    end
    return false
end

local function Inside(item, x, y, pad)
    pad = pad or 0
    return x >= item.l-pad and x <= item.r+pad and y >= item.b-pad and y <= item.t+pad
end

local function Intersection(a, b)
    return math.max(0, math.min(a.r,b.r)-math.max(a.l,b.l))
        * math.max(0, math.min(a.t,b.t)-math.max(a.b,b.b))
end

local function Same(a,b)
    return Intersection(a,b) >= .97 * math.max(a.area,b.area)
        or (math.abs(a.l-b.l)<=3 and math.abs(a.r-b.r)<=3
            and math.abs(a.b-b.b)<=3 and math.abs(a.t-b.t)<=3)
end

local function Alpha(f) return f:GetEffectiveAlpha() end
-- Describe a live layer for ranking. Placeholders are handled separately, and a
-- managed frame remains eligible even when its current fade makes it transparent.
local function Inspect(item)
    local f = item.region
    if UI.PickerHidden.Box(f) then return end
    if not readable(f) then return end
    local frame = f:IsObjectType("Frame")
    if secret(frame) or not frame then return end
    local l,b,w,h = UI.Picker.Bounds(f)
    if not l or l+w <= 0 or b+h <= 0 or l >= UIParent:GetWidth() or b >= UIParent:GetHeight() then return end
    local managed = M.api.Registered(f)
    if not managed then
        local ok, a = pcall(Alpha, f)
        if ok and not secret(a) and type(a) == "number" and a <= 0
            and not (M.api.MinimapFaded and M.api.MinimapFaded(f)) then return end
    end
    local kind = f:GetObjectType()
    if secret(kind) then return end
    local name = UI.Picker.SearchName(f)
    local standard = UI.FrameCatalog.Find(item.path,f,name)
    item.display = standard and standard.name or name or item.path:match('%["([%a_][%w_]*)"%]$')
    item.named = name or item.path:match(":ChildByID%(%d+%)$")
    item.l,item.b,item.r,item.t,item.area = l,b,l+w,b+h,w*h
    item.kind = kind
    item.keep = managed or UI.pendingByRegion[f] or standard or (UI.Picker.catalog and UI.Picker.catalog[f]) or kind == "AuraContainer"
        or kind == "Minimap" or kind == "Button" or kind == "CheckButton" or kind == "EditBox"
    if kind == "Frame" and not item.keep then
        local mouse, count = f:IsMouseEnabled(), f:GetNumRegions()
        local children = f.GetNumChildren and f:GetNumChildren()
        item.bare = not secret(mouse) and not mouse and not secret(count) and count == 0
            and not secret(children) and children and children > 0
    end
    return item
end

local function Check(item)
    if item then
        local ok, value = pcall(Inspect,item)
        if ok then return value end
    end
end

-- Resolve membership through intermediate containers, including ones with no path.
local function Parent(f) return f:GetParent() end
local function Owner(item, byFrame)
    local f = item.region
    for i=1,64 do
        if UI.Picker.Independent(f) or not readable(f) then break end
        local ok, parent = pcall(Parent,f)
        if not ok or secret(parent) or not parent or parent == UIParent then break end
        if byFrame[parent] then return byFrame[parent] end
        f = parent
    end
end

local function Detached(item, parent)
    return UI.Picker.Independent(item.region) or Intersection(item,parent) < .25 * item.area
end

local function First(items, lookup)
    local first
    for _, item in ipairs(items) do
        local owner = Owner(item,lookup)
        if UI.Picker.Independent(item.region) or (owner and Detached(item,owner)) then return item end
        if not first and item.named then first = item end
    end
    first = first or items[1]
    for i=1,64 do
        if not first then break end
        local parent = Owner(first,lookup)
        if not parent or Detached(first,parent) then break end
        if parent.named or parent.keep then first = parent
        else
            local outer = Owner(parent,lookup)
            if not outer then break end
            first = outer
        end
    end
    return first
end

local function Related(f, owner)
    local ok, result = pcall(Descends, f, owner)
    return ok and result
end

local function RefreshBranch(owner, now)
    if not branch or branch.owner ~= owner or now >= branch.expires then
        branch = {owner=owner, frames=UI.Picker.Branch(owner), paths={}, expires=now+.75}
    end
    return branch.frames
end

local function Rank(a,b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    if a.area ~= b.area then return a.area < b.area end
    return a.order < b.order
end

-- Build one list for the entire cluster. Cached membership is short lived;
-- bounds, visibility and click identity are checked against the live object.
local function Parts(owner, stack, lookup, preview, x, y)
    local P = UI.Picker
    local all, members, parts = P.Scratch("all"), P.Scratch("members"), P.Scratch("parts")
    members[owner.region] = owner
    local detached
    local function Include(item)
        if not item or members[item.region] then return end
        members[item.region] = item
        item.order = #all+1
        all[item.order] = item
    end
    local map = owner.region == MinimapCluster
    if not map then P.mapSession = nil end
    if P.Terminal(owner.region) then
        branch = nil
        return parts, members
    end
    local frames = RefreshBranch(owner.region,GetTime())
    local state = map and P.mapSession
    local function Load(f)
        if members[f] then return end
        local related = Related(f,owner.region)
        if not related and not state then return end
        local rank = state and P.MapRank(f,related)
        if state and not rank then return end
        local item = lookup[f]
        if not item then
            item = preview and branch.paths[f] or P.BranchItem(f,preview)
            if preview and item then branch.paths[f] = item end
            item = Check(item)
        end
        if not item then return end
        if state then
            -- Do not pull launchers moved to a separate addon bar into the map.
            if Intersection(item,owner) == 0 then return end
            item.priority, item.keep = rank, true
        end
        Include(item)
    end
    for _, f in ipairs(frames) do Load(f) end
    if state then
        for f in pairs(state.discovered) do
            Load(f)
            if not members[f] then state.discovered[f] = nil end
        end
    end
    for _, item in ipairs(stack) do
        local f = item.region
        if not members[f] then Load(f) end
        if state and members[f] and f ~= owner.region and not state.rank[f] then
            state.discovered[f] = true
        end
    end
    for _, item in ipairs(all) do
        local parent = Owner(item,members) or owner
        local independent = Detached(item,parent)
        if map then
            parts[#parts+1] = item
        elseif independent or not Inside(owner,x,y) and Inside(item,x,y) then
            if Inside(item,x,y) and not detached then detached = item end
        elseif item.keep or ((item.kind == "StatusBar" or not Same(item,parent)) and not Same(item,owner)
            and (not item.bare or item.named)) then
            item.priority = item.kind == "Button" and 4 or item.kind == "AuraContainer" and 2
                or item.kind == "StatusBar" and 3 or item.keep and 1 or 0
            parts[#parts+1] = item
        end
    end
    table.sort(parts,Rank)
    local write = 0
    for _, item in ipairs(parts) do
        local duplicate = false
        if not item.keep then
            for i=1,write do
                if Same(item,parts[i]) then duplicate = true; break end
            end
        end
        if not duplicate then write=write+1; parts[write]=item end
    end
    for i=#parts,write+1,-1 do parts[i]=nil end
    return parts, members, detached
end

local function At(items,x,y,skip)
    for _,item in ipairs(items) do
        if not skip[item.region] and Inside(item,x,y) then return item end
    end
end

-- Each step removes a complete front layer. Preserve underlying surfaces
-- (e.g. the map below its buttons) even when the pointer leaves a button.
local function Peel(parts, hit, skipped)
    local removed = UI.Picker.Scratch("front")
    if hit then removed[hit.region] = true end
    for i,item in ipairs(parts) do
        if not skipped[item.region] then
            local under = false
            for j=1,i-1 do
                local previous = parts[j]
                if not skipped[previous.region] and Intersection(item,previous) > 0 then
                    under = true; break
                end
            end
            if not under then removed[item.region] = true end
        end
    end
    return removed
end

function L.HasDepth() return depth > 0 end

local function CursorStack(items, preview, x, y)
    local P = UI.Picker
    local stack, lookup = P.Scratch("stack"), P.Scratch("lookup")
    for _, item in ipairs(items) do
        if (preview or P.AutoOwner(item.region) == item.region) and Check(item) and Inside(item,x,y) then
            stack[#stack+1],lookup[item.region] = item,item
        end
    end
    return stack,lookup
end

local function FirstAtCursor(stack, lookup, preview, x, y)
    local P = UI.Picker
    local first = First(stack,lookup)
    -- Reparented launchers and the map surface share the cluster's first
    -- level even if the client omitted the cluster from the cursor stack.
    if first and MinimapCluster and first.region ~= MinimapCluster then
        local related = Related(first.region,MinimapCluster)
        if related or lookup[Minimap] or lookup[MinimapCluster] or first.region == Minimap
            or first.kind == "Button" or first.kind == "CheckButton" then
            local cluster = lookup[MinimapCluster] or Check(P.BranchItem(MinimapCluster,preview))
            if cluster and Inside(cluster,x,y) then
                P.MapSeeds()
                if related or P.MapRank(first.region,false) then first = cluster end
            end
        end
    end
    return first
end

-- Keep the current root within the six-pixel margin. A different independent
-- target starts a new selection, even inside that margin.
local function ActiveOwner(first, lookup, preview, x, y)
    local P = UI.Picker
    local owner = root and (lookup[root] or Check(P.BranchItem(root,preview)))
    if root and (not owner or not Inside(owner,x,y,6) or
        (first and first.region ~= root and UI.Picker.Independent(first.region))) then
        L.Reset()
        owner = nil
    end
    owner = owner or first
    if not owner then
        P.mapSession = nil
        if branch then
            branch = nil
            for _, key in ipairs({"all","members","parts","behind","skipped","front"}) do P.Scratch(key) end
        end
        return
    end
    return owner
end

local function Behind(owner, members, stack)
    local P = UI.Picker
    local behind, skipped = P.Scratch("behind"), P.Scratch("skipped")
    for _, item in ipairs(stack) do
        if not members[item.region] and not Related(owner.region,item.region)
            and not (owner.region == MinimapCluster and Related(item.region,MinimapCluster)) then
            behind[#behind+1] = item
        end
    end
    return behind,skipped
end

-- Reconstruct exclusions on every preview. Only siblings first seen after
-- a wheel step join that step. Known overlapping buttons stay reachable.
local function ReplaySteps(parts, skipped)
    for i=2,depth do
        local step = steps[i]
        for f in pairs(step.frames) do skipped[f]=true end
        if step.buttons then
            for _, item in ipairs(parts) do
                if item.kind == "Button" and not step.known[item.region] then
                    local ok, parent = pcall(Parent,item.region)
                    if ok and not secret(parent) and parent == step.buttons then skipped[item.region]=true end
                end
            end
        end
    end
end

local function Current(owner, parts, behind, skipped, limit, x, y)
    if depth==0 then return owner end
    if depth <= limit then
        local part = At(parts,x,y,skipped)
        if part then return part end
    end
    return At(behind,x,y,skipped)
end

-- Called at positive depth only. The next front lookup clears this set.
---@return table<KongRegion, boolean>
local function RemovalSet(parts, hit, skipped, limit)
    if depth < limit then return Peel(parts,hit,skipped) end
    local remove = UI.Picker.Scratch("front")
    if hit then remove[hit.region]=true end
    for _, item in ipairs(parts) do remove[item.region]=true end
    return remove
end

local function Remaining(items, skipped, remove)
    for _,item in ipairs(items) do
        if not skipped[item.region] and (not remove or not remove[item.region]) then return true end
    end
    return false
end

local function More(parts, behind, hit, skipped, limit)
    local remove
    if depth>0 then remove = RemovalSet(parts,hit,skipped,limit) end
    return Remaining(parts,skipped,remove) or Remaining(behind,skipped,remove)
end

-- Wheel history survives the preview. Copy the removed frames before the
-- scratch pool is reused and remember which buttons were already present.
local function SaveStep(parts, members, hit, skipped, limit)
    local step = {frames={}}
    steps[depth+1]=step
    for f in pairs(RemovalSet(parts,hit,skipped,limit)) do
        skipped[f]=true
        step.frames[f]=true
    end
    if hit and hit.kind == "Button" and members[hit.region] then
        local ok, parent = pcall(Parent,hit.region)
        if ok and not secret(parent) and parent then
            step.buttons, step.known = parent, {}
            for _, part in ipairs(parts) do step.known[part.region] = true end
        end
    end
end

-- Apply wheel input after resolving the live owner. Returning an early menu
-- target must leave the wheel history untouched.
function L.Resolve(items, delta, preview, menu)
    local x,y = W.CursorPosition()
    if not x then return end
    local stack,lookup = CursorStack(items,preview,x,y)
    local first = FirstAtCursor(stack,lookup,preview,x,y)
    if menu and (not root or not lookup[root] or (first and UI.Picker.Independent(first.region) and first.region ~= root)) then
        return first
    end
    local owner = ActiveOwner(first,lookup,preview,x,y)
    if not owner then return end
    local parts, members, detached = Parts(owner,stack,lookup,preview,x,y)
    if detached and menu then return detached end
    if detached then
        L.Reset()
        owner = detached
        parts,members = Parts(owner,stack,lookup,preview,x,y)
    end
    local behind, skipped = Behind(owner,members,stack)
    -- Only internal layers count toward this cap. Unrelated windows
    -- under the cluster remain reachable at any depth.
    local limit = owner.region == MinimapCluster and 1 or 3
    local oldDepth = depth
    if delta and delta>0 and depth>0 then
        steps[depth]=nil
        depth=depth-1
        if depth==0 then root=nil end
    end
    ReplaySteps(parts,skipped)
    local hit, previous = Current(owner,parts,behind,skipped,limit,x,y)
    local more = More(parts,behind,hit,skipped,limit)
    if delta and delta<0 and more then
        previous = hit
        if depth==0 then root=owner.region
        else SaveStep(parts,members,hit,skipped,limit) end
        depth=depth+1
        hit=Current(owner,parts,behind,skipped,limit,x,y)
        more=More(parts,behind,hit,skipped,limit)
    end
    if depth ~= oldDepth then
        if depth > 0 then L.Flash(parts,skipped) else L.Pause() end
    end
    return hit, more, previous
end

local function Overlay(level, fill, border)
    local f = W.Frame("Frame", UIParent)
    f:SetFrameStrata(UI.Style.pickerLayers.strata)
    f:SetFrameLevel(level)
    f:EnableMouse(false)
    f:EnableMouseWheel(false)
    W.Backdrop(f, fill, border)
    return f
end

local function Fade(self, elapsed)
    self.remaining = self.remaining - elapsed
    if self.remaining <= 0 then
        self:SetScript("OnUpdate", nil)
        self:Hide()
    else
        self:SetAlpha(self.remaining / (self.duration or .15))
    end
end

-- Bounded pool of non-interactive outlines. Store only coordinates.
function L.Flash(parts, skipped)
    local n = 0
    for _, item in ipairs(parts) do
        if not skipped[item.region] and not UI.pendingByRegion[item.region] then
            n=n+1
            local f = outlines[n] or Overlay(UI.Style.pickerLayers.highlight-1, {0,0,0,0}, W.colors.pickerBorder)
            outlines[n] = f
            f:ClearAllPoints()
            f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT",item.l,item.b)
            f:SetSize(item.r-item.l,item.t-item.b)
            f.remaining, f.duration = .35, .35
            f:SetAlpha(1)
            f:SetScript("OnUpdate",Fade)
            f:Show()
            if n==32 then break end
        end
    end
    for i=n+1,#outlines do outlines[i]:SetScript("OnUpdate",nil); outlines[i]:Hide() end
end

function L.FadeOut(region)
    if UI.pendingByRegion[region] then return end
    local left, bottom, width, height = UI.Picker.Bounds(region)
    if not left then return end
    ghost = ghost or Overlay(UI.Style.pickerLayers.highlight - 1, W.colors.pickerSelection, W.colors.pickerBorder)
    ghost:ClearAllPoints()
    ghost:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
    ghost:SetSize(width, height)
    ghost.remaining = .15
    ghost:SetAlpha(1)
    ghost:SetScript("OnUpdate", Fade)
    ghost:Show()
end

function L.Position(x, y)
    if not hint or not hint:IsShown() then return end
    local width, height = hint.boxWidth, hint.boxHeight
    local room = UIParent:GetWidth() - x - width
    if room < 20 then hint.leftSide = true elseif room > 34 then hint.leftSide = false end
    if y < height + 18 then hint.above = true elseif y > height + 32 then hint.above = false end
    local left = hint.leftSide and x - width - 18 or x + 18
    local bottom = hint.above and y + 18 or y - height - 18
    hint:ClearAllPoints()
    hint:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
end

-- Cache the visible hint by caption and navigation state. Cursor movement alone
-- can reposition the overlay through Position without measuring the text again.
function L.Hint(item, deeper)
    local x, y = W.CursorPosition()
    if not x or (not item and depth == 0) then
        if hint then hint:Hide() end
        return
    end
    if not hint then
        hint = Overlay(UI.Style.pickerLayers.highlight + 1, W.colors.pickerSurface, W.colors.border)
        hint:SetClampedToScreen(true)
        hint.title = W.Label(hint, "", 12, W.colors.text)
        hint.title:SetPoint("TOPLEFT", 8, -6)
        hint.title:SetWordWrap(false)
        hint.note = W.Label(hint, "", 11, W.colors.secondaryText)
        hint.note:SetPoint("TOPLEFT", 8, -22)
    end
    local title = item and (item.display or UI.Picker.SearchName(item.region) or item.path) or "No frame here"
    local back = item and item.hiddenBack or false
    if hint.back == back and hint.caption == title and hint.depth == depth and hint.deeper == deeper and hint:IsShown() then return end
    hint.back = back
    hint.caption, hint.depth, hint.deeper = title, depth, deeper
    local note = depth > 0 and ("Depth " .. depth .. "   Scroll up: back") or ""
    if item and item.placeholder then note = back and "Scroll up: back" or "" end
    if deeper then note = note .. (note ~= "" and "   Down: deeper" or "Scroll down to explore") end
    hint.title:SetText((title:gsub("|", "||"):gsub("[\r\n]", " ")))
    hint.note:SetText(note)
    local measure = hint.title.GetUnboundedStringWidth or hint.title.GetStringWidth
    local width = math.min(320, math.max(measure(hint.title), hint.note:GetStringWidth()) + 17)
    local height = note == "" and 26 or 41
    hint.title:SetWidth(width - 16)
    hint:SetSize(width, height)
    hint.boxWidth, hint.boxHeight = width, height
    hint:Show()
    L.Position(x, y)
end
