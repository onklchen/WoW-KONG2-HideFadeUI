-- Estimate bounds for hidden frames during picking.
local _, UI = ...
local H, W = {}, UI.Controls
UI.PickerHidden = H
local pool, boxes, order = {}, {}, {}
local selected, front
local function number(n)
    return not UI.Model.lib.IsSecretValue(n) and type(n) == "number" and n > -math.huge and n < math.huge
end

local function factor(point, low, high)
    if point:find(low) then return 0 end
    if point:find(high) then return 1 end
    return .5
end

-- Only synthetic previews are filtered. A real hit always uses the usual picker rules.
local function available(f)
    local client = UI.Model.lib.Client or {}
    if client.isForever then
        if f == TalkingHeadFrame or f == VehicleSeatIndicator or f == EncounterBar
            or f == ExtraActionButton1 or f == ZoneAbilityFrame or f == CompactArenaFrame
            or f == ArenaEnemyFramesContainer then return false end
    elseif client.isClassicEra then
        if f == ArenaEnemyFrames or f == ExtraActionButton1 then return false end
    end
    return true
end

local function layout(f)
    if f.systemInfo then return f.systemInfo end
    if f.system and EditModeManagerFrame and EditModeManagerFrame.GetActiveLayoutSystemInfo then
        return EditModeManagerFrame:GetActiveLayoutSystemInfo(f.system,f.systemIndex)
    end
end

local function corner(l,b,h)
    return l and math.abs(l)<.5 and math.abs(b+h-UIParent:GetHeight())<.5
end

-- A hidden frame can report a perfectly valid rectangle at the screen
-- origin before its first layout. A deliberate custom anchor is still valid.
local function anchor(f, width, height, scale, saved)
    local point, relative, other, x, y
    local count = f.GetNumPoints and f:GetNumPoints() or 0
    if count == 1 and not saved then
        point, relative, other, x, y = f:GetPoint(1)
    elseif count == 0 or saved then
        local info = layout(f)
        local a = info and not info.anchorInfo2 and info.anchorInfo
        if not a then return end
        point, relative, other, x, y = a.point, a.relativeTo, a.relativePoint, a.offsetX, a.offsetY
        scale = scale / f:GetScale()
    end
    if not point or not number(x) or not number(y) then return end
    if type(relative) == "string" then relative = _G[relative]
    elseif not relative then relative = UIParent end
    if not relative or relative == f then return end
    local l,b,w,h = UI.Picker.Bounds(relative,true)
    if not l or (relative ~= UIParent and corner(l,b,h) and not relative:IsVisible()) then return end
    other = other or point
    return l + factor(other,"LEFT","RIGHT")*w + x*scale - factor(point,"LEFT","RIGHT")*width,
        b + factor(other,"BOTTOM","TOP")*h + y*scale - factor(point,"BOTTOM","TOP")*height
end

local function setting(index, key)
    return EditModeManagerFrame:GetSettingValue(Enum.EditModeSystem.UnitFrame,
        Enum.EditModeUnitFrameSystemIndices[index], Enum.EditModeUnitFrameSetting[key])
end

local function partyStyle()
    return EditModeManagerFrame:UseRaidStylePartyFrames()
end

-- Describe the member layout for a hidden container. False excludes an inactive
-- party layout, while nil lets geometry try the frame's own bounds.
local function group(f)
    if f == PartyFrame or f == CompactPartyFrame then
        local ok, compact = pcall(partyStyle)
        if ok and type(compact) == "boolean" and compact ~= (f == CompactPartyFrame) then return false end
        if f == PartyFrame then return 4, f.MemberFrame1 end
        if not f.memberUnitFrames or not EditModeManagerFrame or not EditModeManagerFrame.ShouldRaidFrameUseHorizontalRaidGroups then return end
        local horizontal = EditModeManagerFrame:ShouldRaidFrameUseHorizontalRaidGroups(f.groupType)
        return 5, f.memberUnitFrames[1], horizontal, PartyFrame
    elseif f == BossTargetFrameContainer then
        return f.BossTargetFrames and #f.BossTargetFrames or 5, Boss1TargetFrame
    elseif f == CompactArenaFrame or f == ArenaEnemyFramesContainer or f == ArenaEnemyFrames then
        local ok, size = pcall(setting,"Arena","ViewArenaSize")
        local count = ok and Enum.ViewArenaSize and size and (size == Enum.ViewArenaSize.Two and 2 or 3)
        return count or nil, f.memberUnitFrames and f.memberUnitFrames[1] or ArenaEnemyFrame1
    end
end

-- Reproduce the vertical layout slot without inserting the pet into the
-- managed container. Its current parent may still be PlayerFrame.
local function petSlot(f,w,h)
    local host = f.layoutParent or PlayerBottomManagedFrameContainer or PlayerFrameBottomManagedFramesContainer
    if not host or not UI.Model.api.CanReadRegion(host) then return end
    local scale = host:GetEffectiveScale()/UIParent:GetEffectiveScale()
    local l,b,width,height = UI.Picker.Bounds(host,true)
    if not l or corner(l,b,height) then
        width,height = (host.fixedWidth or host:GetWidth())*scale,0
        l,b = anchor(host,width,height,scale)
    end
    if not l or width<=0 or corner(l,b,height) then return end
    local offset = (host.topPadding or 0)+(f.topPadding or 0)
    if host.GetLayoutChildren then
        for _,child in ipairs(host:GetLayoutChildren()) do
            if child ~= f and child.layoutIndex and child.layoutIndex < f.layoutIndex then
                local _,_,top,bottom = host:GetChildPadding(child)
                local _,ch = host:GetChildSize(child)
                offset = offset + top + bottom + ch*(host.respectChildScale and child:GetScale() or 1) + (host.spacing or 0)
            end
        end
    end
    local shift = (host.leftPadding or 0)-(host.rightPadding or 0)+(f.leftPadding or 0)-(f.rightPadding or 0)
    return l+(width-w+shift*scale)/2,b+height-offset*scale-h
end

-- In Forever the secondary bar occupies the first slot above MainActionBar.
-- Do not infer this slot on layouts with a different stack (e.g. gamepad).
local function progressSlot(f,scale)
    if not EditModeUtil or not EditModeUtil.GetBottomActionBars or not ACTION_BARS_RELATIVE_TO_BASE_POSITIONING then return end
    local bars = EditModeUtil:GetBottomActionBars()
    local base = bars[1]
    if not base or bars[2] ~= f or not base:IsVisible() then return end
    local l,b,_,h = UI.Picker.Bounds(base)
    if not l or corner(l,b,h) or not number(BOTTOM_ACTION_BARS_SPACER_Y) then return end
    local a = EditModeManagerFrame:GetDefaultAnchor(f)
    local baseInfo = EditModeManagerFrame:GetDefaultAnchor(base)
    local offset = baseInfo and baseInfo.bottomBarExcludeFromStackIncrement and 0 or base:GetHeight()+BOTTOM_ACTION_BARS_SPACER_Y
    return l+(a and a.bottomBarOffsetX or 0)*scale,b+offset*scale
end

local function position(f,l,b,w,h,scale)
    local info = layout(f)
    local default = info and info.isInDefaultPosition
    local suspect = not l or corner(l,b,h)
    if f == PetFrame and default ~= false and not f.ignoreFramePositionManager
        and (default or suspect or f:GetParent()==f.layoutParent) then
        return petSlot(f,w,h)
    end
    if f == SecondaryStatusTrackingBarContainer and (UI.Model.lib.Client or {}).isForever
        and default ~= false and (default or suspect) and not f.skipAutomaticPositioning then
        return progressSlot(f,scale)
    end
    if default and f.isManagedFrame and f.GetNumPoints and f:GetNumPoints()==0 then return end
    if not suspect then return l,b end
    if default == false then
        local x,y = anchor(f,w,h,scale,true)
        if x then return x,y end
    end
    if f.isManagedFrame and default ~= false and (not f.GetNumPoints or f:GetNumPoints()==0) then return end
    local x,y = anchor(f,w,h,scale)
    if x and not corner(x,y,h) then return x,y end
    -- Managed default anchors can be nominal placeholders (e.g. CENTER).
    if f.isManagedFrame and default ~= false then return end
    x,y = anchor(f,w,h,scale,true)
    if x and not corner(x,y,h) then return x,y end
end

-- A visible group shell qualifies only if every expected member is hidden.
local function hidden(f, visible, n, member)
    if visible == nil then return false end
    if visible and not n and f.GetEffectiveAlpha then
        local alpha = f:GetEffectiveAlpha()
        if number(alpha) and alpha == 0 then visible = false end
    end
    if visible then
        if not n or not member then return false end
        for i=1,n do
            local child = (f.memberUnitFrames or f.BossTargetFrames or {})[i] or f["MemberFrame"..i]
            if not child or child:IsVisible() ~= false then return false end
        end
    end
    return true
end

-- A collapsed container can report an empty layout. Measure its members
-- in UIParent units before applying the container's anchor.
local function groupSize(f, n, member, horizontal, scale)
    local unit = member:GetEffectiveScale()/UIParent:GetEffectiveScale()
    local mw,mh = member:GetWidth()*unit, member:GetHeight()*unit
    if not number(mw) or not number(mh) or mw<=0 or mh<=0 then return end
    local gap = (f.spacing or 0)*scale
    if f == CompactArenaFrame and f.memberUnitFrames and f.memberUnitFrames[2] then
        local _,_,_,_,offset = f.memberUnitFrames[2]:GetPoint(1)
        if number(offset) then gap = math.abs(offset)*unit end
    end
    if not number(gap) or gap < 0 then gap = 0 end
    local w = horizontal and (mw+gap)*n-gap or mw
    local h = horizontal and mh or (mh+gap)*n-gap
    return w,h,gap
end

local function fitsScreen(l,b,w,h)
    -- Reject off-screen and near-full-screen boxes before publishing a hit target.
    if not (number(l) and number(b) and number(w) and number(h)) or w<2 or h<2
        or l+w<=0 or b+h<=0 or l>=UIParent:GetWidth() or b>=UIParent:GetHeight()
        or (w>=UIParent:GetWidth()*.95 and h>=UIParent:GetHeight()*.95) then return false end
    return true
end

-- Estimate a hidden target's box without showing it. Do not publish a
-- partial rectangle to the overlay pool if any measurement fails.
local function geometry(f, box)
    if UI.Model.api.IsReservedRegion(f) then return end
    if f == SecondaryStatusTrackingBarContainer and StatusTrackingBarManager then
        local bars = StatusTrackingBarManager.barContainers
        if bars and bars[2] ~= f then return end
    end
    local n, member, horizontal, host = group(f)
    if n == false or n == 0 then return end
    local l,b,w,h,visible = UI.Picker.Bounds(f,true)
    if not hidden(f,visible,n,member) then return end
    local scale = f:GetEffectiveScale()/UIParent:GetEffectiveScale()
    if not number(scale) or scale<=0 then return end
    local gap = 0
    if n and n > 1 and n <= 10 and member then
        w,h,gap = groupSize(f,n,member,horizontal,scale)
        if not w then return end
        local source = host or f
        local x,y = anchor(source,w,h,source:GetEffectiveScale()/UIParent:GetEffectiveScale())
        if x then l,b = x,y
        elseif l then
            local _,bottom,_,height = UI.Picker.Bounds(f,true)
            b = bottom+height-h
        end
    end
    if not l then
        w,h = w or f:GetWidth()*scale, h or f:GetHeight()*scale
        if w<=0 or h<=0 then return end
    end
    l,b = position(f,l,b,w,h,scale)
    if not fitsScreen(l,b,w,h) then return end
    box.l,box.b,box.w,box.h = l,b,w,h
    box.count,box.horizontal,box.gap = n and n>1 and n<=10 and n or 1,horizontal,gap
    return true
end

function H.Box(f)
    local box = boxes[f]
    return box and box.active and box or nil
end

function H.ResetHit()
    selected, front = nil, nil
end

function H.Clear()
    for _, overlay in ipairs(pool) do overlay:Hide() end
    boxes,order,selected,front = {},{},nil,nil
end

function H.Index()
    H.Clear()
    for f,path in pairs(UI.Picker.catalog) do
        if available(f) then
            local entry = UI.FrameCatalog.Find(path)
            local box = {region=f,path=path,name=entry and entry.name or path,order=entry and entry.order or 0}
            boxes[f],order[#order+1] = box,box
        end
    end
    table.sort(order,function(a,b)
        return a.order < b.order or (a.order == b.order and a.path < b.path)
    end)
    -- Paint in the same front-to-back order used for wheel navigation.
    local levels = UI.Style.pickerLayers
    for i,box in ipairs(order) do
        box.level = math.max(levels.capture + 1, levels.staged - i)
    end
end

-- Revalidate each hidden target before reusing its overlays. One group box can
-- consume several slots, so release unused overlays only after painting all boxes.
function H.Update(create, paint, candidate)
    local used = 0
    for _,box in ipairs(order) do
        local f = box.region
        local ok,valid = pcall(geometry,f,box)
        box.active = ok and valid and candidate(f,true,true,box.path,true) ~= nil
        if box.active then
            local api = UI.Model.api
            local alpha = api.Registered(f) and not api.IsDisabled(f) and 1 or .5
            local n, gap = box.count, box.gap
            local dx = box.horizontal and (box.w+gap)/n or 0
            local dy = box.horizontal and 0 or (box.h+gap)/n
            local width = dx>0 and dx-gap or box.w
            local height = dy>0 and dy-gap or box.h
            for i=1,n do
                used = used+1
                local overlay = pool[used]
                if not overlay then
                    overlay = create({0,.8,1,.055},{0,.85,1,.58})
                    overlay.label = W.Label(overlay,"",12,{.45,.94,1,1})
                    overlay.label:SetPoint("CENTER")
                    overlay.label:SetWordWrap(false)
                    pool[used] = overlay
                end
                if overlay.boxAlpha ~= alpha then
                    overlay:SetAlpha(alpha)
                    overlay.boxAlpha = alpha
                end
                if overlay.boxLevel ~= box.level then
                    overlay:SetFrameLevel(box.level)
                    overlay.boxLevel = box.level
                end
                paint(overlay,box.l+(i-1)*dx,box.b+(n-i)*dy,width,height)
                local text = i==1 and height>=15 and box.name or ""
                if overlay.caption~=text then overlay.caption=text; overlay.label:SetText(text) end
                if overlay.label:GetStringWidth()+6<=width then overlay.label:Show() else overlay.label:Hide() end
            end
        end
    end
    for i=used+1,#pool do pool[i]:Hide() end
end

-- Hidden hits follow the last live layer. Keep identity across samples so
-- moving away or a real unit appearing cannot redirect a pending click.
function H.Resolve(items, delta, preview, menu, candidate)
    if #order == 0 then return UI.PickerLayers.Resolve(items,delta,preview) end
    local hits = UI.Picker.Scratch("hiddenHits")
    local x,y = W.CursorPosition()
    for _,box in ipairs(order) do
        if box.active and x and x>=box.l and x<=box.l+box.w and y>=box.b and y<=box.b+box.h then
            local item = candidate(box.region,true,preview,box.path,true)
            if item then
                item.placeholder,item.display = true,box.name.." (hidden)"
                hits[#hits+1] = item
            end
        end
    end
    local layers = UI.PickerLayers
    if #hits==0 then
        selected,front = nil,nil
        return layers.Resolve(items,delta,preview)
    end
    local live,more = layers.Resolve(items,nil,preview)
    local first = (live or more or layers.HasDepth()) and 0 or 1
    -- Moving from the exposed edge of a placeholder into an overlap starts
    -- at the new front. Only retain depth while that front stays the same.
    local base = first == 1 and hits[1].region or (live and live.region)
    local index = 0
    if selected and base==front then
        for i,item in ipairs(hits) do if item.region==selected then index=i end end
    end
    local previous
    if index==0 and first==0 and (more or not delta or delta>=0) then
        if delta then live,more,previous = layers.Resolve(items,delta,preview) end
    else
        index = math.max(first,math.min(#hits,math.max(first,index)+(delta and (delta<0 and 1 or -1) or 0)))
    end
    if menu then for _,item in ipairs(hits) do items[#items+1]=item end end
    local hit = hits[index]
    selected,front = hit and hit.region,base
    if hit then hit.hiddenBack = index > first end
    return hit or live,index<#hits,previous
end
