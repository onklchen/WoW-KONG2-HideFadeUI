-- Search for frames and stage selections for configuration.
local _, UI = ...
local M, W, P = UI.Model, UI.Controls, UI.Picker
local C, D, S = UI.FrameCatalog, UI.FrameDiscovery, UI.SearchProviders
local CanRead = M.api.CanReadRegion
local Fold, Rank = C.Fold, C.Rank
local F = {}
UI.FrameSearch = F

local rowHeight, maxHeight, arrowWidth = 30, 300, 22
local pause, probesPerUpdate, millisecondsPerUpdate = .08, 384, .8
local indexRefreshInterval = 5
local suggestionLimit, firstPageSize, morePageSize = 8, 12, 20
local childMenuLimit = 3
local moreResult, loadingResult, emptyChild = {}, {}, {}

local function Better(a, b)
    if (a.provider ~= nil) ~= (b.provider ~= nil) then return a.provider ~= nil end
    if a.exact ~= b.exact then return a.exact == true end
    if a.priority ~= b.priority then return a.priority < b.priority end
    local aLast, bLast = a.automaticExcluded == true, b.automaticExcluded == true
    if aLast ~= bLast then return not aLast end
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.standard and b.standard then
        if a.standard.popularity ~= b.standard.popularity then return a.standard.popularity > b.standard.popularity end
        if a.hidden ~= b.hidden then return not a.hidden end
        return a.standard.order < b.standard.order
    end
    if a.hidden ~= b.hidden then return not a.hidden end
    if a.namedFrame ~= b.namedFrame then return a.namedFrame == true end
    if #a.label ~= #b.label then return #a.label < #b.label end
    if a.label ~= b.label then return a.label < b.label end
    return a.path < b.path
end

-- Provider labels are query metadata only. Deduplicate on the actual region
-- and keep the existing path so the chosen draft never depends on the label.
local function Add(state, item, rank, explicit)
    if not F.reference and M.api.IsReservedRegion(item.region) then return end
    local configured = state.configured[item.region] or state.configured[item.path]
    if state.notices and item.standard then
        item.providerNotice = S.Notice(state.notices, item.standard.path)
    end
    if item.standard and state.trackerPath == item.standard.path then item.trackerNotice = true end
    -- A configured counterpart remains selectable beside the provider.
    -- Preserve the ordinary configured filter for blank searches and unrelated frames.
    if configured and not item.exact and not item.provider and (state.suggestions or not (item.providerNotice or item.trackerNotice)) then return end
    item.select = configured and true or false
    if state.shown[item.region] or state.shown[item.path] then return end
    item.rank = rank
    if item.technical and not explicit and not state.expanded and rank ~= 0 then
        if not state.deferredSeen[item.region] then
            state.deferredSeen[item.region] = true
            state.deferred[#state.deferred + 1] = item
        end
        return
    end
    if item.provider then
        item.label = item.providerName .. " · " .. item.provider
    else
        item.label = item.standard and item.standard.name or UI.Sidebar.FrameTitle(UI.PathLabel(item.path))
    end
    local previous = state.pagePositions[item.region]
    if previous then
        if Better(item, state.page[previous]) then state.page[previous] = item end
    else
        local position = #state.page + 1
        state.page[position], state.pagePositions[item.region] = item, position
    end
    return true
end

local function Resolve(text)
    text = text:match("^%s*(.-)%s*$")
    local region, path, reason = M.api.ResolvePath(text)
    if not region and text ~= "" and not text:find("%c") then
        local named, namedPath = M.api.ResolvePath(P.FieldPath(text))
        if named then return named, namedPath end
    end
    return region, path, reason
end

local function QueueName(state, region)
    local key = state.index.byRegion[region]
    local rank = Rank(key, state)
    if rank then
        local queue = state.names[rank + 1]
        queue[#queue + 1] = region
    end
    local roots
    if #key >= 3 and #key < #state.key and state.key:find(key, 1, true) == 1 then
        roots = state.specificFields.roots
    elseif rank or (#state.words > 1 and key:find(state.words[1], 1, true)) then
        roots = state.otherFields.roots
    end
    if roots then roots[#roots + 1] = region end
end

local function ReadNamed(region)
    local name = P.SearchName(region)
    if not name then return end
    -- A verified global name avoids searching the parent chain for a path.
    local global = _G[name]
    local path = not M.api.Registered(region) and not M.lib.IsSecretValue(global) and global == region and P.FieldPath(name) or nil
    return P.SearchCandidate(region, path)
end

local function NextNamed(state, rank)
    local queue = state.names[rank + 1]
    local region = queue[queue.at]
    if not region then return false end
    queue.at = queue.at + 1
    if not state.shown[region] then
        local item = ReadNamed(region)
        if item then
            if rank == 0 then item.exact = true end
            Add(state, item, rank)
        end
    end
    return true
end

-- These fields are searchable aliases. The Child menu has its own hover job.
local function InspectField(state, fields)
    local branch = fields.nested or fields.branch
    if not branch then
        local region = fields.roots[fields.at]
        if not region then return false end
        fields.at = fields.at + 1
        local item = state.shown[region] or ReadNamed(region)
        if item then fields.branch = {region = item.region, path = item.path} end
        return true
    end
    local ok, key, region
    if CanRead(branch.region, true) then ok, key, region = pcall(next, branch.region, branch.field) end
    if not ok or M.lib.IsSecretValue(key) or key == nil then
        if fields.nested then fields.nested = nil else fields.branch = nil end
        return true
    end
    branch.field = key
    if M.lib.IsSecretValue(region)
        or (type(region) ~= "table" and type(region) ~= "userdata") then return true end
    local kind = type(key)
    if kind == "number" and key == math.floor(key) then
        key = "" .. key
    elseif kind ~= "string" then return true end
    -- Brackets, quotes and escapes are all removed by Fold. Build the actual
    -- frame path only after the folded field is a match or a branch to follow.
    branch.foldedPath = branch.foldedPath or Fold(branch.path)
    local label = branch.foldedPath .. Fold(key)
    local rank = Rank(label, state)
    local descend = not fields.nested and not rank and state.key:find(label, 1, true) == 1
    if rank or descend then
        local path = branch.path .. P.FieldPath(branch.field)
        local item = P.SearchCandidate(region, path)
        if item then
            if rank then
                -- A match in the leaf itself is more specific than the parent's name.
                local specific = Rank(Fold(key), state) or state.key:find(branch.foldedPath, 1, true) == 1
                    and #state.key > #branch.foldedPath
                if rank == 0 then item.exact = true end
                Add(state, item, rank, specific)
            else fields.nested = item end
        end
    end
    return true
end

local function MouseOver(region)
    if not region or not region:IsShown() then return false end
    local ok, value = pcall(region.IsMouseOver, region)
    return ok and not M.lib.IsSecretValue(value) and value == true
end

local function CancelTimer(name)
    local token = F[name]
    F[name] = nil
    if not token then return end
    local timer = token.timer
    token.callback, token.timer = nil, nil
    if timer then timer:Cancel() end
end

local function Later(name, delay, callback)
    CancelTimer(name)
    local token = {callback = callback}
    F[name] = token
    local function Run()
        if F[name] ~= token then return end
        F[name] = nil
        local pending = token.callback
        token.callback, token.timer = nil, nil
        pending()
    end
    if C_Timer and C_Timer.NewTimer then
        token.timer = C_Timer.NewTimer(delay, Run)
    elseif C_Timer and C_Timer.After then C_Timer.After(delay, Run)
    else Run() end
end

local function SyncLoading()
    local busy = not not (F.scanning or F.childJob)
    if busy == F.loading or not F.dots then return end
    F.loading = busy
    if F.input.kongSearchIcon then F.input.kongSearchIcon:SetShown(not busy) end
    if F.spinner then F.spinner:SetShown(busy) end
    F.dots:SetShown(busy and F.input:GetText() ~= "")
    F.loadingDriver:SetScript("OnUpdate", nil)
    if busy then
        local time, current = 0, 1
        F.dots:SetText(".")
        F.loadingDriver:SetScript("OnUpdate", function(_, elapsed)
            time = time + elapsed
            if F.spinnerTexture then F.spinnerTexture:SetRotation(-time * 2 * math.pi) end
            local step = math.floor(time / .25) % 3 + 1
            if step ~= current then
                current = step
                F.dots:SetText(string.rep(".", step))
            end
        end)
    end
end

local function Preview()
    local active = F.items and F.items[F.activeRow]
    local item = F.childHover or (F.hoverRow and F.hoverRow.item) or (F.childRow and F.childRow.item) or active
    if item and not item.region then item = nil end
    if P.searchPreview ~= item then P.SearchPreview(item) end
end

local function CloseChild()
    F.clickedRow = nil
    CancelTimer("childDelay")
    CancelTimer("childClose")
    local menu = F.childMenu
    if menu and menu.items[menu.count + 1] == loadingResult then menu.items[menu.count + 1] = moreResult end
    F.childRow, F.childHover, F.childJob, F.childMenu = nil, nil, nil, nil
    if F.childDriver then F.childDriver:SetScript("OnUpdate", nil) end
    if F.childPanel then F.childPanel:Hide() end
    SyncLoading()
end

local function StopSearch()
    CancelTimer("dismissSearch")
    CancelTimer("browsePress")
    CancelTimer("debounce")
    F.scanning = false
    CloseChild()
    if F.driver then F.driver:SetScript("OnUpdate", nil) end
    F.query, F.activeRow, F.hoverRow, F.items, F.count = nil, nil, nil, nil, 0
    F.arrowRow = nil
    if P.searchPreview then P.SearchPreview() end
end

local function CloseResults()
    if F.results and F.results:IsShown() then F.results:Hide() else StopSearch() end
end

function F.Close()
    if F.reference then F.dialog:Hide() else CloseResults() end
end

function F.EndSession()
    F.Close()
    local input = F.sidebarInput
    if input then
        input:ClearFocus()
        if input:GetText() ~= "" then input:SetText("") end
    end
    F.index = nil
end

function F.InvalidateIndex()
    F.index = nil
    D.Reset()
end

local function FinishChoice(item)
    if item and item.provider and not (item.trackerCheck or S.StillActive)(item) then
        CloseResults()
        UI.Status(item.trackerCheck and "This tracker is no longer active. Search again." or "This addon bar is no longer active. Search again.")
        return
    end
    local valid = item and P.SearchCandidate(item.region, item.path)
    if not valid then UI.Status("Frame unavailable. Search again."); return end
    local input, reference = F.input, F.reference
    if reference then
        F.Close()
        reference(valid.region, valid.path)
        return
    end
    -- Stage before clearing the filter. Failure keeps the query available.
    local entry, reason = UI.PickRegion(valid.region, valid.path, nil, nil, item.select)
    if not entry then UI.Status(reason or "Could not select this frame. Search again."); return end
    CloseResults()
    input:ClearFocus()
    input:SetText("")
    UI.Sidebar.Reveal(entry)
end

local function OnRow(row)
    return row and (MouseOver(row) or MouseOver(row.browse))
end

local function CloseChildAfterLeave()
    if not F.childRow or F.clickedRow then return end
    Later("childClose", .25, function()
        if F.hoverRow == F.childRow or F.arrowRow or F.childHover or OnRow(F.childRow) or MouseOver(F.childPanel) then return end
        CloseChild()
        Preview()
    end)
end

local function ChildHints(root, query)
    local children = {}
    local parent = Fold(P.SearchName(root.region) or "")
    local relative
    if parent ~= "" and #query.key > #parent and query.key:find(parent, 1, true) == 1 then
        relative = {key = query.key:sub(#parent + 1), words = {}}
    end
    P.WalkChildren(root.region, function(region, depth)
        if depth == 0 then return end
        local name = Fold(P.SearchName(region) or "")
        local leaf = parent ~= "" and name:find(parent, 1, true) == 1 and name:sub(#parent + 1) or name
        local rank = Rank(leaf, relative or query)
        children[#children + 1] = {region = region, depth = depth, rank = rank or 4, order = #children + 1}
    end, coroutine.yield)
    table.sort(children, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.depth ~= b.depth then return a.depth < b.depth end
        return a.order < b.order
    end)
    return children, relative or query
end

local function BetterChild(a, b)
    if a.priority ~= b.priority then return a.priority < b.priority end
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.depth ~= b.depth then return a.depth < b.depth end
    return Better(a, b)
end

-- Hover checks only known descendants and immediate named children. Expanding
-- resumes this job and is the first point where a full walk is allowed.
local function ChildPages(state, root)
    local page, tail, seen = {}, {}, {}
    local limit, deeper = firstPageSize, false
    local function Suggest(region, path, depth)
        if seen[region] then return end
        coroutine.yield()
        if state.configured[region] or (not F.reference and M.api.IsReservedRegion(region)) then
            if D.HasChildren(region) then deeper = true end
            return
        end
        if not path and not P.SearchName(region) then deeper = true; return end
        local item = P.SearchCandidate(region, path)
        if not item or state.configured[item.path] then
            if D.HasChildren(region) then deeper = true end
            return
        end
        if item.technical then deeper = true; return end
        if #page >= limit then deeper = true; return end
        item.label, item.depth = UI.PathLabel(item.path), depth
        item.rank = Rank(Fold(UI.Sidebar.FrameParts(item.label)), state) or 4
        seen[region], seen[item.path] = true, true
        page[#page + 1] = item
        if D.HasChildren(region) then deeper = true end
    end
    for _, node in ipairs(D.Curated(root.region)) do
        if D.Distance(node.region, root.region, D.Catalog()) then Suggest(node.region, node.path, node.depth) end
    end
    local direct = D.Children(root.region, true, true)
    for _, region in ipairs(direct) do
        if #page >= limit then deeper = true; break end
        if D.Distance(region, root.region) == 1 then Suggest(region, nil, 1) end
    end
    table.sort(page, BetterChild)
    if not deeper and not direct.limited and not D.HasRegions(root.region) then return page end
    coroutine.yield(page)
    local hints, query = ChildHints(root, state)
    page, limit = {}, morePageSize
    local function AddChild(item, hasMore)
        page[#page + 1] = item
        if #page == limit and hasMore then
            table.sort(page, BetterChild)
            coroutine.yield(page)
            page, limit = {}, morePageSize
        end
    end
    for index, hint in ipairs(hints) do
        coroutine.yield()
        local region = hint.region
        if not seen[region] and not state.configured[region] and (F.reference or not M.api.IsReservedRegion(region)) then
            local item = P.SearchCandidate(region)
            if item and not seen[item.path] and not state.configured[item.path] then
                seen[item.path] = true
                local label = UI.PathLabel(item.path)
                local leaf = UI.Sidebar.FrameParts(label)
                item.label, item.depth = label, hint.depth
                item.rank = Rank(Fold(leaf), query) or hint.rank
                if item.technical then
                    tail[#tail + 1] = item
                else
                    AddChild(item, index < #hints or #tail > 0)
                end
            end
        end
    end
    table.sort(tail, BetterChild)
    for index, item in ipairs(tail) do
        AddChild(item, index < #tail)
    end
    table.sort(page, BetterChild)
    return page
end

local function EscapeText(text)
    return (text:gsub("|", "||"))
end

local function MatchRanges(label, state)
    local positions = {}
    for position in label:gmatch("()[%w\128-\255]") do positions[#positions + 1] = position end
    local folded = Fold(label)
    local ranges = {}
    local function Collect(key)
        local offset = 1
        while key ~= "" do
            local first, last = folded:find(key, offset, true)
            if not first then return end
            ranges[#ranges + 1] = {positions[first], positions[last]}
            offset = last + 1
        end
    end
    Collect(state.key)
    if #ranges == 0 then for _, word in ipairs(state.words) do Collect(word) end end
    table.sort(ranges, function(a, b) return a[1] < b[1] end)
    local merged = {}
    for _, range in ipairs(ranges) do
        local previous = merged[#merged]
        if previous and range[1] <= previous[2] then
            previous[2] = math.max(previous[2], range[2])
        else
            merged[#merged + 1] = range
        end
    end
    return merged
end

local function HighlightPart(text, original, start, ranges)
    local ending = #text
    if text ~= original and text:sub(-3) == "..." then ending = ending - 3 end
    local pieces, offset = {}, 1
    for _, range in ipairs(ranges) do
        local first = math.max(1, range[1] - start + 1)
        local last = math.min(ending, range[2] - start + 1)
        if first <= last then
            pieces[#pieces + 1] = EscapeText(text:sub(offset, first - 1))
            pieces[#pieces + 1] = W.ColorText(W.colors.accent, EscapeText(text:sub(first, last)))
            offset = last + 1
        end
    end
    pieces[#pieces + 1] = EscapeText(text:sub(offset))
    return table.concat(pieces)
end

-- Cache the result's display parts but fit them for each width. Match against
-- the full name so truncation does not shift highlight offsets.
-- Reserve width for the provider tag before truncating the frame label; the
-- tag identifies the provider even when the displayed name is shortened.
local function ResultTitle(item, width)
    if not item.display then
        item.display = UI.PathLabel(item.path)
        if item.provider then item.child = item.providerName
        elseif item.standard then item.child = item.standard.name
        else item.child, item.parent = UI.Sidebar.FrameParts(item.display) end
        local ok, kind
        if CanRead(item.region) then ok, kind = pcall(function() return item.region:GetObjectType() end) end
        if ok and not M.lib.IsSecretValue(kind) and type(kind) == "string" then
            local name = P.SearchName(item.region)
            item.kind = (name and "" or "Unnamed ") .. kind
        end
        local status = item.hidden and "Hidden"
        local details = status and (item.kind and (status .. " " .. item.kind) or status) or item.kind
        item.suffix = details and (" (" .. details .. ")")
    end
    local tag = item.provider and (" · " .. item.provider) or (item.providerNotice or item.trackerNotice) and " · Blizzard"
    local prefix, name, suffix = UI.Sidebar.FitResult(item.child, item.parent, item.suffix, width, tag)
    if item.hidden and not suffix then
        prefix, name, suffix = UI.Sidebar.FitResult(item.child, item.parent, " (Hidden)", width, tag)
    end
    local full = item.parent and (item.parent .. " > " .. item.child) or item.child
    local ranges = MatchRanges(full, F.query)
    local title = HighlightPart(name, item.child, item.parent and #item.parent + 4 or 1, ranges)
    if prefix then title = HighlightPart(prefix, item.parent, 1, ranges) .. " > " .. title end
    if tag then title = title .. W.ColorText(W.colors.muted, EscapeText(tag)) end
    if suffix then title = title .. W.ColorText(W.colors.muted, EscapeText(suffix)) end
    return title
end

local function ResultHelp(item)
    local details = item.display .. (item.suffix or "")
    if item.provider then
        details = item.label .. "\n" .. details
        if item.providerRole then
            details = details .. "\nBlizzard: " .. item.providerRole.name .. " (" .. item.providerRole.path .. ")"
        end
        if item.trackerCheck then return EscapeText(UI.Compatibility.FrameHelp(item.region, item.path, details)) end
        if S.IsWindowAnchor(item) then
            details = details .. "\nThis bar anchors a native window only. Pick the actual window to fade it."
        end
        details = details .. "\n\nDisable fading in " .. item.provider
            .. " for this bar, or enable Override Alpha Control in Kong (alpha only)."
    elseif item.standard then
        details = item.standard.name .. "\n" .. details
        if item.providerNotice then
            details = details .. "\n" .. item.providerNotice
                .. " active. The Blizzard bar may be hidden or replaced."
                .. "\n\nFor an addon bar, disable addon fading or enable Override Alpha Control in Kong."
        end
    end
    return EscapeText(UI.Compatibility.FrameHelp(item.region, item.path, details))
end

local HoverRow, VisibleRows, LoadMore, LoadMoreChildren

local function Choose(item, panel)
    if item == moreResult then
        if panel == F.childPanel then LoadMoreChildren() else LoadMore() end
    elseif item and item.region then FinishChoice(item) end
end

local function ShowChild(row, items, keepScroll)
    local left, bottom, _, height = P.Bounds(row)
    if #items == 0 or not left then return end
    local panel = F.childPanel
    local menuWidth = F.results:GetWidth()
    local menuHeight = math.min(maxHeight, #items * rowHeight + 12, UIParent:GetHeight() - 16)
    -- Anchor outside the entire result panel, including the arrow strip
    -- and scrollbar. Keep the route across the row open for left menus.
    local panelLeft = P.Bounds(F.results)
    left = panelLeft or left
    local right = left + menuWidth + 2
    panel.opensLeft = right + menuWidth > UIParent:GetWidth() - 8
    local x = panel.opensLeft and left - menuWidth - 2 or right
    panel:SetFrameLevel(F.results:GetFrameLevel() + 10)
    panel:ClearAllPoints()
    panel:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", math.max(8, x),
        math.max(8, math.min(bottom + height - menuHeight, UIParent:GetHeight() - menuHeight - 8)))
    panel:SetSize(menuWidth, menuHeight)
    panel.painting = true
    panel.viewport, panel.items = menuHeight - 12, items
    W.SizeMenuContent(panel.scroll, menuWidth - 10, #items * rowHeight, panel.viewport)
    if keepScroll then UI.Layout.ClampScroll(panel.scroll)
    else panel.scroll:SetVerticalScroll(0) end
    panel.painting = nil
    VisibleRows(panel)
    panel:Show()
end

local function CacheChild(state, region, menu)
    local order = state.childOrder
    for index, cached in ipairs(order) do
        if cached == region then table.remove(order, index); break end
    end
    if #order == childMenuLimit then
        state.childMenus[table.remove(order, 1)] = nil
    end
    order[#order + 1], state.childMenus[region] = region, menu
end

local function RunChildPage(row, item, state, menu, append)
    local job = menu.job
    F.childMenu, F.childJob = menu, job
    SyncLoading()
    -- Resume child discovery in bounded slices. The query and the pooled row must
    -- still identify this item before a page can update the menu.
    F.childDriver:SetScript("OnUpdate", function()
        if F.query ~= state or F.childRow ~= row or row.item ~= item then CloseChild(); return end
        local deadline = debugprofilestop and debugprofilestop() + millisecondsPerUpdate
        for _ = 1, 12 do
            local ok, page = coroutine.resume(job)
            if not ok then
                state.childMenus[item.region] = nil
                CloseChild()
                geterrorhandler()(page)
                return
            end
            if page then
                F.childJob = nil
                F.childDriver:SetScript("OnUpdate", nil)
                if coroutine.status(job) == "dead" then menu.job = nil end
                for _, child in ipairs(page) do
                    menu.count = menu.count + 1
                    menu.items[menu.count] = child
                end
                menu.items[menu.count + 1] = menu.job and moreResult or menu.count == 0 and emptyChild or nil
                CacheChild(state, item.region, menu)
                SyncLoading()
                if menu.count == 0 and menu.job and menu.explicit then
                    LoadMoreChildren()
                else
                    ShowChild(row, menu.items, append)
                end
                return
            end
            if deadline and debugprofilestop() >= deadline then return end
        end
    end)
end

local function StartChild(row, item, state, explicit)
    if F.childRow ~= row or row.item ~= item or row.query ~= state then return end
    local cached = state.childMenus[item.region]
    if cached and GetTime() < cached.expires then
        F.childMenu = cached
        CacheChild(state, item.region, cached)
        if explicit and cached.count == 0 and cached.job then LoadMoreChildren()
        else ShowChild(row, cached.items) end
    else
        local job = coroutine.create(function() return ChildPages(state, item) end)
        RunChildPage(row, item, state, {job = job, items = {}, count = 0, explicit = explicit, expires = GetTime() + D.lifetime}, false)
    end
end

LoadMoreChildren = function()
    local state, row, menu = F.query, F.childRow, F.childMenu
    if not state or not row or not menu or menu.items[menu.count + 1] ~= moreResult then return end
    menu.items[menu.count + 1], F.childHover = loadingResult, nil
    ShowChild(row, menu.items, true)
    RunChildPage(row, row.item, state, menu, true)
end

-- The label and arrow form one hover target. Only a press can pin a
-- request while the asynchronous child search is still running.
HoverRow = function(row, arrow)
    local browse = row.browse and row.browse:IsShown()
    F.arrowRow = arrow and row or nil
    if F.childRow == row then
        CancelTimer("childClose")
    else
        CloseChild()
        local item, state = row.item, F.query
        if browse and item and item.region and state then
            F.childRow = row
            Later("childDelay", .3, function()
                if F.query == state and F.childRow == row and row.item == item and F.hoverRow == row then
                    StartChild(row, item, state)
                end
            end)
        end
    end
    F.hoverRow = row
    Preview()
end

-- GLOBAL_MOUSE_DOWN, focus loss and the button press can arrive in either
-- order. Only dismiss an unclaimed press after all three have run.
local function DismissOutside()
    local input = F.input
    if F.browsePress or F.dismissSearch then return end
    Later("dismissSearch", 0, function()
        if input ~= F.input or F.browsePress then return end
        CloseResults()
        if input:HasFocus() then input:ClearFocus() end
    end)
end

local function ClaimBrowsePress()
    CancelTimer("dismissSearch")
    local input = F.input
    Later("browsePress", 0, function()
        -- Keep the sidebar geometry stable without rebuilding the query.
        if F.input == input and F.results:IsShown() and W.TopPopup() == F.results
            and not input:HasFocus() and not W.focusedEdit then
            F.restoringFocus = true
            input:SetFocus()
            F.restoringFocus = nil
        end
    end)
end

local function ResultRow(panel, index)
    local row = panel.rows[index]
    if row then return row end
    row = W.Frame("Button", panel.scroll.content)
    row:SetHeight(rowHeight)
    -- Commit the visible hit on press. Focus loss can recycle a row
    -- before mouse-up, so never dispatch a second selection on release.
    row:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and self.item and self.query == F.query then
            Choose(self.item, panel)
        end
    end)
    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints()
    hover:SetColorTexture(unpack(W.colors.hover))
    hover:Hide()
    row:HookScript("OnHide", function() hover:Hide() end)
    W.Tooltip(row)
    row.label = W.Label(row, "")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.add = W.Label(row, "Add", nil, W.colors.accent)
    row.add:SetWidth(46)
    row.add:SetJustifyH("CENTER")
    if panel == F.results then
        -- Sibling buttons with disjoint bounds. The row handles Add on
        -- press, so the arrow must own its entire strip from mouse-down.
        local arrow = W.Button(panel.scroll.content, "", arrowWidth, nil, "Browse child frames", "flat", rowHeight)
        arrow:HookScript("OnMouseDown", function(_, button)
            if button ~= "LeftButton" or not row.item or not row.item.region or row.query ~= F.query then return end
            ClaimBrowsePress()
            CancelTimer("childClose")
            CancelTimer("childDelay")
            if F.childRow ~= row then CloseChild(); F.childRow = row end
            if F.clickedRow == row then CloseChild(); Preview(); return end
            F.clickedRow = row
            -- A press is not a new hover. Leave may already have fired.
            if F.childJob then F.childMenu.explicit = true
            elseif F.childMenu and F.childMenu.job and F.childMenu.count == 0 then LoadMoreChildren()
            else StartChild(row, row.item, F.query, true) end
        end)
        arrow:SetPoint("LEFT", row, "RIGHT")
        W.SubmenuArrow(arrow)
        row.browse = arrow
    end
    row.add:SetPoint("RIGHT")
    row.label:SetPoint("LEFT", 5, 0)
    row.label:SetPoint("RIGHT", -50, 0)
    local function Enter(self)
        hover:Show()
        if panel == F.childPanel then
            CancelTimer("childClose")
            F.childHover = row.item
            Preview()
        else
            HoverRow(row, self == row.browse)
        end
    end
    local function Leave(self)
        if self == row.browse and F.arrowRow == row then F.arrowRow = nil end
        if F.arrowRow == row or OnRow(row) then return end
        hover:Hide()
        if panel == F.childPanel then
            F.childHover = nil
        elseif F.hoverRow == row then
            F.hoverRow = nil
            if F.childDelay then CloseChild() end
        end
        CloseChildAfterLeave()
        Preview()
    end
    row:HookScript("OnEnter", Enter)
    row:HookScript("OnLeave", Leave)
    if row.browse then
        row.browse:HookScript("OnEnter", Enter)
        row.browse:HookScript("OnLeave", Leave)
    end
    panel.rows[index] = row
    return row
end

-- A recycled button cannot keep the previous item's submenu or hover.
local function BindResult(row, item, width)
    if row.item ~= item or row.query ~= F.query then
        if F.arrowRow == row then F.arrowRow = nil end
        if F.childRow == row then CloseChild() end
        if F.hoverRow == row then F.hoverRow = nil end
    end
    row.item, row.labelWidth, row.query = item, width, F.query
    row.add:SetShown(item.region ~= nil)
    if row.browse then row.browse:SetShown(item.frame and D.HasChildren(item.region) or false) end
    if item.region then
        row.add:SetText(F.reference and "Use" or item.select and "Select" or "Add")
        row.label:SetText(ResultTitle(item, width))
        row.help = ResultHelp(item)
    else
        local label = item == moreResult and "Load more results…"
            or item == emptyChild and "No available child frames" or "Loading results…"
        row.label:SetText(W.ColorText(item == moreResult and W.colors.accent or W.colors.muted, label))
        row.help = nil
    end
end

-- Bind only the visible slice of search results. A pooled row can change identity
-- on scroll, so clear its old child menu and hover state before previewing it again.
VisibleRows = function(panel)
    local items = panel.items or {}
    local offset = panel.scroll:GetVerticalScroll()
    local first = math.floor(offset / rowHeight) + 1
    local last = math.min(#items, math.ceil((offset + panel.viewport) / rowHeight))
    local count = math.max(0, last - first + 1)
    local width = math.max(1, panel.scroll.content:GetWidth() - (panel == F.results and 55 + arrowWidth or 55))
    for index = 1, count do
        local row = ResultRow(panel, index)
        local actual = first + index - 1
        local item = items[actual]
        if row.index ~= actual then
            row.index = actual
            row:SetPoint("TOPLEFT", 0, -(actual - 1) * rowHeight)
            row:SetPoint("TOPRIGHT", row.browse and -arrowWidth or 0, -(actual - 1) * rowHeight)
        end
        if row.item ~= item or row.labelWidth ~= width or row.query ~= F.query then
            BindResult(row, item, width)
        end
        local active = panel == F.results and F.activeRow == actual
        row.add:SetAlpha(active and 1 or .75)
        row.label:SetAlpha((active or item.region) and 1 or .8)
        row:Show()
    end
    for index = count + 1, #panel.rows do
        local row = panel.rows[index]
        if F.childRow == row then CloseChild() end
        if F.hoverRow == row then F.hoverRow = nil end
        row.item, row.query = nil, nil
        if F.arrowRow == row then F.arrowRow = nil end
        if row.browse then row.browse:Hide() end
        row:Hide()
    end
    Preview()
end

local function Paint(items, scanning)
    local panel = F.results
    if scanning and #items == 0 and not panel:IsShown() then return end
    local width = math.min(math.max(F.input:GetWidth(), 300), UIParent:GetWidth() - 16)
    local height = math.min(maxHeight, UIParent:GetHeight() - 16)
    if not scanning and #items > 0 then height = math.min(height, #items * rowHeight + 12) end
    panel.painting = true
    F.count, F.items, panel.items, panel.viewport = #items, items, items, height - 12
    if F.activeRow and F.activeRow > F.count then F.activeRow = F.count > 0 and F.count or nil end
    if panel:GetWidth() ~= width or panel:GetHeight() ~= height then panel:SetSize(width, height) end
    panel.empty:SetShown(not scanning and #items == 0)
    panel.scroll:SetShown(#items > 0)
    W.SizeMenuContent(panel.scroll, width - 10, #items * rowHeight, panel.viewport)
    UI.Layout.ClampScroll(panel.scroll)
    panel:Show()
    panel.painting = nil
    VisibleRows(panel)
    if not F.hoverRow and MouseOver(panel) then
        for _, row in ipairs(panel.rows) do
            if row.item and OnRow(row) then HoverRow(row, MouseOver(row.browse)); break end
        end
    end
end

local function AppendItem(state, item)
    if not state.shown[item.region] and not state.shown[item.path] then
        state.count = state.count + 1
        state.items[state.count] = item
        state.shown[item.region], state.shown[item.path] = item, item
    end
end

local function AppendPage(state)
    table.sort(state.page, Better)
    for _, item in ipairs(state.page) do AppendItem(state, item) end
    state.page, state.pagePositions = {}, {}
end

local function FinishPage(state, hasMore)
    F.driver:SetScript("OnUpdate", nil)
    F.scanning = false
    SyncLoading()
    AppendPage(state)
    state.items[state.count + 1] = hasMore and moreResult or nil
    if not hasMore then
        state.names, state.specificFields, state.otherFields = nil, nil, nil
        state.shown, state.deferred, state.deferredSeen = nil, nil, nil
    end
    Paint(state.items, false)
end

local function SearchIndex()
    local index = F.index
    if not index then
        index = {entries = {}, byRegion = {}}
        F.index = index
    end
    if index.completed and GetTime() - index.completed >= indexRefreshInterval then
        index.cursor, index.completed = nil, nil
    end
    return index
end

local function IndexNext(index)
    local ok, region = pcall(EnumerateFrames, index.cursor)
    if not ok or M.lib.IsSecretValue(region) or not region or region == index.cursor then
        index.cursor, index.completed = nil, GetTime()
        return
    end
    index.cursor = region
    if index.byRegion[region] then return end
    -- Visibility and path validity are checked per query.
    local name = P.SearchName(region)
    if name then
        -- One ordered list of handles. Keep the folded search key in the
        -- deduplication map and reuse FrameDiscovery's name on a match.
        index.byRegion[region] = Fold(name)
        index.entries[#index.entries + 1] = region
    end
end

local function FieldsRemain(fields)
    return fields.branch or fields.roots[fields.at]
end

local function PendingResults(state)
    if not state.namesReady then return true end
    for _, queue in ipairs(state.names) do
        if queue[queue.at] then return true end
    end
    return FieldsRemain(state.specificFields) or FieldsRemain(state.otherFields) or state.deferred[state.deferredAt]
end

local function NextResult(state)
    if NextNamed(state, 0) or NextNamed(state, 1)
        or InspectField(state, state.specificFields)
        or NextNamed(state, 2) or NextNamed(state, 3) then return true end

    -- Broad field scans are the expensive tier. With name results to offer,
    -- let the first page finish before walking all their fields.
    local fields = state.otherFields
    if state.firstPage and not fields.started and state.count + #state.page > 0 and FieldsRemain(fields) then
        return false
    end
    if InspectField(state, fields) then
        fields.started = true
        return true
    end

    if not state.expanded then return false end
    local item = state.deferred[state.deferredAt]
    if not item then return false end
    state.deferredAt = state.deferredAt + 1
    Add(state, item, item.rank, true)
    return true
end

local function EarlyNames(state)
    if not state.firstPage then return false end
    local exact, prefix = state.names[1], state.names[2]
    local ready = #exact - exact.at + #prefix - prefix.at + 2
    if ready < state.limit - state.count - #state.page then return false end
    return NextNamed(state, 0) or NextNamed(state, 1)
end

local function Update()
    local state = F.query
    if not state then return end
    local index = state.index
    local deadline = debugprofilestop and debugprofilestop() + millisecondsPerUpdate
    local nativeRemaining = deadline and probesPerUpdate or 60
    for _ = 1, probesPerUpdate do
        if not state.namesReady then
            local region = index.entries[state.named]
            if region then
                state.named = state.named + 1
                QueueName(state, region)
            elseif index.completed then
                state.namesReady = true
            -- A cold index can pause once it has enough strong name matches.
            elseif not EarlyNames(state) then
                if nativeRemaining == 0 then break end
                nativeRemaining = nativeRemaining - 1
                IndexNext(index)
            end
        elseif not NextResult(state) then
            FinishPage(state, PendingResults(state))
            return
        end
        if state.count + #state.page >= state.limit then
            FinishPage(state, PendingResults(state))
            return
        end
        if deadline and debugprofilestop() >= deadline then return end
    end
end

local function StartPage(state, continuing)
    local standard = state.standard
    if standard then
        while state.count < state.limit and standard[state.standardAt] do
            AppendItem(state, standard[state.standardAt])
            state.standardAt = state.standardAt + 1
        end
        if standard[state.standardAt] then FinishPage(state, true); return end
        state.standard = nil
    end
    if state.catalogOnly and not continuing then FinishPage(state, type(EnumerateFrames) == "function"); return end
    if not state.fullSearch then
        if state.count == 0 then CloseResults()
        else FinishPage(state, false) end
        return
    end
    if state.count >= state.limit then FinishPage(state, true); return end

    state.items[state.count + 1] = continuing and loadingResult or nil
    F.scanning = true
    SyncLoading()
    Paint(state.items, true)
    if state.generalStarted then
        F.driver:SetScript("OnUpdate", Update)
        return
    end
    Later("debounce", pause, function()
        if F.query ~= state or not UI.window:IsShown() then return end
        state.generalStarted = true
        state.index = type(EnumerateFrames) == "function" and SearchIndex() or nil
        state.namesReady = not state.index
        if state.namesReady or state.count >= state.limit then FinishPage(state, not state.namesReady)
        else F.driver:SetScript("OnUpdate", Update) end
    end)
end

LoadMore = function()
    local state = F.query
    if not state or state.items[state.count + 1] ~= moreResult then return end
    CloseChild()
    state.firstPage, state.limit, state.expanded = false, state.count + morePageSize, true
    StartPage(state, true)
end

local function Suggestible(item)
    if item.hidden or item.automaticExcluded then return false end
    if item.standard.path == "PartyFrame" then
        -- The parent can be shown while it hosts the raid-style party frames.
        local ok, shown = pcall(function()
            local check = item.region.ShouldShow
            return type(check) ~= "function" or check(item.region)
        end)
        return ok and not M.lib.IsSecretValue(shown) and shown == true
    end
    return true
end

local function CollectStandard(state)
    local groups = {}
    local entries = state.suggestions and C.suggestions or C.entries
    for _, entry in ipairs(entries) do
        local rank
        if state.suggestions then
            if not groups[entry.group] then rank = 0 end
        else
            rank = C.Match(entry, state)
        end
        if rank then
            local region, path = M.api.ResolvePath(entry.path)
            local item = P.SearchCandidate(region, path)
            if item then
                item.standard = entry
                if state.key == Fold(entry.path) then item.exact = true end
                if not state.suggestions or Suggestible(item) then
                    local added = Add(state, item, rank, true)
                    if added and state.suggestions then
                        groups[entry.group] = true
                        if #state.page == suggestionLimit then break end
                    end
                end
            end
        end
    end
    -- These helpers have a parent key, not a global frame name. Look up
    -- their actual paths only for targeted queries, even without an index.
    if state.fullSearch then
        for _, field in ipairs(C.fieldHints) do
            local rank = state.key:find(field.trigger, 1, true) and Rank(field.key, state)
            if rank then
                local region, path = M.api.ResolvePath(field.path)
                local item = region and P.SearchCandidate(region, path)
                if item then
                    if state.key == field.key then item.exact = true end
                    Add(state, item, rank, true)
                end
            end
        end
    end
    table.sort(state.page, Better)
    state.standard, state.standardAt = state.page, 1
    state.page, state.pagePositions = {}, {}
end

local function AddProvider(state, region, path, label, addon, role, rank, check)
    local item = P.SearchCandidate(region, path)
    if not item then return end
    item.trackerCheck = check
    item.provider, item.providerName, item.providerRole = addon, label, role
    if state.key == Fold(path) then item.exact = true end
    Add(state, item, rank, true)
end

local function Search()
    local text = F.input:GetText():match("^%s*(.-)%s*$")
    local query = C.Query(text)
    local key = query.key
    local _, characters = key:gsub("[^\128-\191]", "")
    if not F.input:HasFocus() or key == "" and (text ~= "" or F.reference) then CloseResults(); return end
    local state = {
        key = key, words = query.words, text = text, suggestions = text == "", fullSearch = characters >= 3,
        configured = not F.reference and UI.Sidebar.configured or {},
        named = 1, names = {{at = 1}, {at = 1}, {at = 1}, {at = 1}},
        specificFields = {roots = {}, at = 1}, otherFields = {roots = {}, at = 1},
        firstPage = true, limit = firstPageSize,
        count = 0, items = {}, shown = {}, page = {}, pagePositions = {},
        deferred = {}, deferredSeen = {}, deferredAt = 1, childMenus = {}, childOrder = {},
    }
    StopSearch()
    F.query = state
    F.results.painting = true
    F.results.scroll:SetVerticalScroll(0)
    F.results.painting = nil
    if not F.reference then
        state.notices = S.Collect(state, AddProvider)
        state.trackerPath = UI.Compatibility.CollectTracker(state, AddProvider)
    end
    -- Exact paths bypass the broad scan. Matching provider hints may precede
    -- an exact Blizzard path, but Enter without a selection still uses that path.
    if text ~= "" then
        local region, path = Resolve(text)
        local exact = region and P.SearchCandidate(region, path)
        if exact then
            exact.exact = true
            if Add(state, exact, 0, true) then
                FinishPage(state, false)
                return
            end
        end
    end
    CollectStandard(state)
    if state.fullSearch and #state.standard > 0 then
        -- A catalog match is useful on its own. Enumerate only on request.
        state.catalogOnly = true
    end
    StartPage(state)
end

local function CreatePanel(child)
    local panel = W.Frame("Frame", UIParent)
    panel:SetFrameStrata("FULLSCREEN_DIALOG"); panel:SetFrameLevel(child and 1010 or 1000)
    panel:SetClampedToScreen(true); panel:EnableMouse(true)
    W.MenuBackdrop(panel)
    panel.scroll = W.Scroll(panel)
    panel.scroll:SetPoint("TOPLEFT", 5, -6)
    panel.scroll:SetPoint("BOTTOMRIGHT", -5, 6)
    panel.rows = {}
    panel.scroll:HookScript("OnVerticalScroll", function()
        if panel.painting or not panel.items then return end
        if child then F.childHover = nil
        else CloseChild(); F.hoverRow, F.arrowRow = nil, nil end
        VisibleRows(panel)
    end)
    panel:Hide()
    return panel
end

local function BuildLoading(input)
    local dots = W.Label(input, ".", "help", W.colors.accent)
    dots:SetWidth(18)
    dots:SetPoint("RIGHT", -25, 0)
    dots:SetJustifyH("LEFT")
    dots:Hide()
    local spinnerTexture
    local spinner = W.TryTemplate("Frame", input, "SpinnerTemplate")
        or W.TryTemplate("Frame", input, "LoadingSpinnerTemplate")
    if not spinner then
        spinner = input:CreateTexture(nil, "ARTWORK")
        spinner:SetTexture("Interface/Common/StreamCircle")
        spinner:SetVertexColor(unpack(W.colors.accent))
        spinnerTexture = spinner
    end
    spinner:SetSize(16, 16)
    spinner:SetPoint("LEFT", 7, 0)
    spinner:Hide()
    input.loadingWidgets = {dots = dots, spinner = spinner, texture = spinnerTexture, driver = W.Frame("Frame", input)}
end

local function UseInput(input)
    local panel, widgets = F.results, input.loadingWidgets
    F.input, F.loading = input, false
    F.dots, F.spinner, F.spinnerTexture, F.loadingDriver = widgets.dots, widgets.spinner, widgets.texture, widgets.driver
    panel:ClearAllPoints()
    if F.reference then panel:SetPoint("TOPLEFT", input, "BOTTOMLEFT", 0, -4)
    else panel:SetPoint("BOTTOMLEFT", input, "TOPLEFT", 0, 4) end
    panel.keepAnchor = input
end

local function BindInput(input, sidebar)
    local panel = F.results
    if sidebar then
        input:SetScript("OnEvent", function(self)
            if not MouseOver(self) and not MouseOver(panel) and not panel.containsMouse() then
                if panel:IsShown() then DismissOutside() else self:ClearFocus() end
            end
        end)
        input:HookScript("OnEditFocusGained", function(self) pcall(self.RegisterEvent, self, "GLOBAL_MOUSE_DOWN") end)
        local function StopWatching(self) self:UnregisterEvent("GLOBAL_MOUSE_DOWN") end
        input:HookScript("OnEditFocusLost", StopWatching)
        input:HookScript("OnHide", StopWatching)
    end
    -- Focus transitions can report the same text repeatedly while the
    -- search field resizes. Keep the current query and its child menu alive.
    local lastText = input:GetText()
    input:HookScript("OnTextChanged", function(self, userInput)
        if not UI.window:IsShown() then return end
        local text = self:GetText()
        if text == lastText and (not userInput or not self:HasFocus()) then return end
        lastText = text
        if sidebar then UI.FilterList() end
        if F.input == input then Search() end
    end)
    input:HookScript("OnEditFocusGained", function()
        lastText = input:GetText()
        if F.input == input and not F.restoringFocus then Search() end
    end)
    input:HookScript("OnEditFocusLost", function()
        if F.input == input and not MouseOver(panel) and not panel.containsMouse() then
            if panel:IsShown() then DismissOutside() else CloseResults() end
        end
    end)
    input:SetScript("OnEscapePressed", function()
        if panel.cancelInput() then return end
        F.Close()
        input:ClearFocus()
    end)
    if input.SetAltArrowKeyMode then input:SetAltArrowKeyMode(false) end
    input:SetScript("OnArrowPressed", function(_, key)
        if not panel:IsShown() or F.count == 0 or (key ~= "UP" and key ~= "DOWN") then return end
        CloseChild()
        F.hoverRow, F.arrowRow = nil, nil
        local active = F.activeRow or (key == "UP" and F.count + 1 or 0)
        F.activeRow = math.max(1, math.min(F.count, active + (key == "UP" and -1 or 1)))
        local y = (F.activeRow - 1) * rowHeight
        local scroll = panel.scroll
        local pos = scroll:GetVerticalScroll()
        if y < pos then scroll:SetVerticalScroll(y)
        elseif y + rowHeight > pos + panel.viewport then scroll:SetVerticalScroll(y + rowHeight - panel.viewport) end
        UI.Layout.ClampScroll(scroll)
        VisibleRows(panel)
    end)
    input:SetScript("OnEnterPressed", function()
        local selected = panel:IsShown() and F.items and F.items[F.activeRow]
        if selected then Choose(selected, panel); return end
        local first = F.items and F.items[1]
        if first and first.exact and F.query and F.query.text == input:GetText():match("^%s*(.-)%s*$") then
            FinishChoice(first)
            return
        end
        local region, path = Resolve(input:GetText())
        if region then FinishChoice({region = region, path = path}) end
    end)
end

function F.Build(parent)
    local input = W.SidebarSearch(parent, "Search & Add Frames", "Search Frames")
    local panel, child = CreatePanel(false), CreatePanel(true)
    panel.empty = W.Label(panel, "No matching frames", "help")
    panel.empty:SetPoint("TOPLEFT", 10, -10)
    F.sidebarInput, F.results, F.driver = input, panel, W.Frame("Frame", parent)
    F.childPanel, F.childDriver = child, W.Frame("Frame", parent)
    BuildLoading(input)
    UseInput(input)
    child:SetScript("OnEnter", function() CancelTimer("childClose") end)
    child:SetScript("OnLeave", CloseChildAfterLeave)
    child:SetScript("OnHide", function()
        child.items = nil
        for _, row in ipairs(child.rows) do
            row.item, row.query = nil, nil
        end
    end)
    -- Popup dismissal and focus loss both run during a single mouse press.
    -- A scroll child can own the hit even when its panel reports no hit.
    panel.dismissOutside = DismissOutside
    panel.containsMouse = function()
        if MouseOver(child) then return true end
        if F.browsePress or F.clickedRow and OnRow(F.clickedRow) then return true end
        if F.arrowRow and F.arrowRow.item and F.arrowRow.browse:IsShown() then return true end
        if F.hoverRow and OnRow(F.hoverRow) then return true end
        if F.childHover and child:IsShown() then return true end
        if child:IsShown() then
            for _, row in ipairs(child.rows) do
                if row.item and OnRow(row) then return true end
            end
        end
        return false
    end
    panel.cancelInput = function()
        if child:IsShown() or F.childJob then CloseChild(); Preview(); return true end
    end
    panel:SetScript("OnHide", function()
        StopSearch()
        panel.items = nil
        for _, row in ipairs(panel.rows) do
            row.item, row.query = nil, nil
        end
    end)
    W.Popup(panel)
    panel:Hide()
    BindInput(input, true)
    return input
end

function F.ChooseReference(accept)
    F.Close()
    if not F.dialog then
        local dialog = W.Window("KongConfigFrameReference", UIParent, "Select reference frame", 430, 108)
        local input = W.SidebarSearch(dialog, "Search frames")
        input:SetPoint("TOPLEFT", dialog, "TOPLEFT", 20, -53)
        input:SetPoint("TOPRIGHT", dialog, "TOPRIGHT", -20, -53)
        dialog.input = input
        BuildLoading(input)
        BindInput(input, false)
        dialog:SetScript("OnHide", function()
            CloseResults()
            F.reference = nil
            UseInput(F.sidebarInput)
            input:ClearFocus()
            input:SetText("")
        end)
        W.Popup(dialog)
        dialog:Hide()
        F.dialog = dialog
    end
    F.reference = accept
    UseInput(F.dialog.input)
    F.dialog:Show()
    F.dialog.input:SetFocus()
end
