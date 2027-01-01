-- Minimap Visibility
do
    -- Map, container and cluster share a single visibility controller. Only
    -- the two stock parents may be hidden. The map always owns its local state.
    local _, A = ...
    local Map = {}
    A.MinimapVisibility = Map
    local Native, Runtime = A.NativeVisibility, A.FrameRuntime
    local readable, secret = A.RegionAccess.CanRead, A.Conditions.IsSecretValue
    local owner
    -- Publish identities before alpha capture. The weak reservation also
    -- protects an old object after its global or child reference changes.
    local knownCluster, knownContainer, knownMap, selectionDirty
    local function Discover()
        local cluster, map = _G.MinimapCluster, _G.Minimap
        if secret(map) then map = nil end
        if secret(cluster) then cluster = nil end
        local child
        if readable(cluster) then
            local current = cluster.MinimapContainer
            if not secret(current) then child = current end
        end
        if rawequal(cluster, knownCluster) and rawequal(map, knownMap)
            and rawequal(child, knownContainer) then return selectionDirty end
        -- A resolver may notice a replacement before the next layout event.
        selectionDirty = true
        knownCluster, knownMap, knownContainer = cluster, map, child
        if cluster then Native.Protect(cluster, Map) end
        if map then Native.Protect(map, Map) end
        if child then Native.Protect(child, Map) end
        return true
    end

    function Map.IsMap(region, refresh)
        if secret(region) or not region then return false end
        if refresh or not rawequal(knownCluster, _G.MinimapCluster) then Discover() end
        return rawequal(region, _G.Minimap) or rawequal(region, _G.MinimapCluster)
            or rawequal(region, knownContainer) or Native.ReservedBy(region, Map)
    end

    -- Zone text and other siblings have no Minimap ancestor.
    function Map.FocusOwner(region)
        if rawequal(region, _G.MinimapCluster) then return owner end
    end

    local function Candidate(region, key)
        if secret(region) or not region then return end
        local record = Kong_Frames[region]
        if record and record[key] and readable(region) and Runtime.Enabled(record, region) then return region end
    end

    function Map.Select(key)
        selectionDirty = nil
        return Candidate(knownMap, key) or Candidate(knownCluster, key) or Candidate(knownContainer, key)
    end

    local function Read(frame, method)
        if not readable(frame) then return end
        local ok, value = pcall(frame[method], frame)
        if ok and not secret(value) then return value end
    end

    -- Revalidate the two stock links on layout changes and visibility decisions.
    -- Hover only needs the resolved surface and the remaining visible links.
    local function Resolve(region, settings)
        if settings.minimapHide ~= "cluster" and settings.minimapHide ~= "container" then return end
        Discover()
        local cluster, container, map = knownCluster, knownContainer, knownMap
        -- Discover filters secret identities. Read guards each child at its
        -- GetParent call. Reject missing links so two nils cannot match.
        if not cluster or not container or not map or not readable(cluster) then return end
        if region ~= map and region ~= container and region ~= cluster then return end
        if map == container or map == cluster or container == cluster then return end
        if Read(map, "GetParent") == container and Read(container, "GetParent") == cluster then
            return settings.minimapHide == "cluster" and cluster or container, map
        end
    end

    local function CanReveal(target, map)
        if Read(map, "IsShown") ~= true or Read(map, "GetParent") ~= knownContainer
            or Read(knownContainer, "GetParent") ~= knownCluster then return false end
        if target == knownContainer then return Read(knownCluster, "IsVisible") == true end
        return target == knownCluster and Read(knownContainer, "IsShown") == true
            and Read(Read(knownCluster, "GetParent"), "IsVisible") == true
    end

    function Map.Owner() return owner end

    function Map.Hovered()
        return owner and A.GroupRuntime.FrameAreaHovered(owner) and Read(knownMap, "IsVisible") == true
    end

    local function Enable(region)
        owner = region
        Native.Enable(region, Resolve, CanReveal)
    end

    local function Disable()
        local old = owner
        owner = nil
        Native.Disable(old)
    end

    A.FrameRelationships.RegisterOption("minimapButtons", Map.IsMap,
        {"Minimap", "MinimapCluster", "MinimapCluster.MinimapContainer"})
    A.FrameFeatures.Register("minimapHide", Map.Select, Enable, Disable, Discover)
end

-- Minimap Buttons
do
    -- One local opacity factor for addon buttons and Blizzard controls.
    -- The map never takes part in the fade.
    local _, A = ...
    local provider, motion = A.MinimapProvider, A.FadeController
    local secret, readable = A.Conditions.IsSecretValue, A.RegionAccess.CanRead
    local buttons = {}
    A.MinimapButtons = buttons
    local owner, entries, inside, factor, dirty
    local icons, controls, paths, external, remaining
    local pending = setmetatable({}, {__mode = "k"})

    local Applies = A.MinimapVisibility.Select

    local function Reason(button, entry)
        if A.NativeVisibility.BlocksAlpha(button) then return "blocked" end
        local record = Kong_Frames[button]
        if record and record.managementEnabled ~= false then return "managed" end
        if not readable(button) or A.RegionAccess.IsReserved(button) then return "blocked" end
        local protected = button:IsProtected()
        if secret(protected) or protected ~= false then return "protected" end
        if entry.control then return end
        if provider.OwnFade(button) then return "fading" end
        local parent = button:GetParent()
        if secret(parent) or secret(_G.Minimap) then return "blocked" end
        if not rawequal(parent, _G.Minimap) then return "moved" end
        if not readable(parent) then return "blocked" end
    end

    local function LocalAlpha(button)
        local value = button:GetAlpha()
        if not secret(value) and type(value) == "number" and value >= 0 and value <= 1 then return value end
    end

    -- Never restore over a newer external write or through a new owner's fader.
    -- A plain reparent can leave our zero behind, so give back its old value.
    local function Release(button, entry, reason)
        if entry.last and (not reason or reason == "moved") and not A.NativeVisibility.BlocksAlpha(button) then
            local alpha = LocalAlpha(button)
            if alpha and A.AlphaOwnership.SameAlpha(alpha, entry.last) and alpha ~= entry.base then
                button:SetAlpha(entry.base)
            end
        end
        entry.last, entry.base = nil, nil
    end

    -- A group can disappear in combat. Use the existing discovery pass,
    -- including combat recovery, after native reservations are up to date.
    local function RestoreDropped(button, entry)
        local reason = Reason(button, entry)
        if (reason == "blocked" or reason == "protected") and not A.NativeVisibility.BlocksAlpha(button) then
            return
        end
        pending[button] = nil
        Release(button, entry, reason)
    end

    local function RetryDropped()
        for button, entry in pairs(pending) do pcall(RestoreDropped, button, entry) end
        if not next(pending) then A.FrameFeatures.retryMembers = nil end
    end

    local function Drop(button, entry)
        entries[button] = nil
        if remaining then remaining[button] = nil end
        if not entry.last or entry.last == entry.base then return end
        pending[button] = entry
        pcall(RestoreDropped, button, entry)
        if pending[button] then A.FrameFeatures.retryMembers = RetryDropped end
    end

    local function Update(button, entry, opacity)
        local reason = Reason(button, entry)
        if reason then
            -- A temporary access loss is not a handoff. Keep the last pair
            -- until a safe read can distinguish our zero from a foreign write.
            if reason ~= "blocked" and reason ~= "protected" then Release(button, entry, reason) end
            return reason
        end
        local alpha = LocalAlpha(button)
        if not alpha then return "blocked" end
        if not entry.last or not A.AlphaOwnership.SameAlpha(alpha, entry.last) then entry.base = alpha end
        local target = entry.base * opacity
        if not A.AlphaOwnership.AtTarget(alpha, target) then button:SetAlpha(target) end
        entry.last = target
    end

    local function Paint(moving, value)
        if not owner then return false end
        factor = value
        local endpoint = inside and 1 or 0
        for button, entry in pairs(moving and remaining or entries) do
            -- Reconsider skipped icons at group boundaries, never on every
            -- animation step. A linked icon can still move during the fade.
            if not moving or not entry.reason then
                local opacity = remaining and not remaining[button] and endpoint or value
                local ok, reason = pcall(Update, button, entry, opacity)
                if not ok then reason = "blocked" end
                entry.reason = reason
            end
        end
        if value == endpoint then remaining = nil end
        return true
    end

    local function Remember(button, control, name)
        if entries and not entries[button] then
            local entry = pending[button] or {}
            pending[button] = nil
            entry.control, entry.name = control, name
            entries[button] = entry
            -- Other listeners can collect the same button during registration.
            -- Check its final parent at the next shared mouse sample.
            if not dirty then A.Mouseover.Invalidate() end
            dirty = true
        end
    end

    -- The picker can read the same path list without starting the fader.
    function buttons.ControlNames()
        local specific
        if A.Client.isClassicEra then
            specific = "MiniMapTracking MinimapZoneTextButton MinimapToggleButton MinimapZoomIn MinimapZoomOut "
                .. "MinimapCluster.BorderTop MiniMapBattlefieldFrame MiniMapMailFrame"
        else
            specific = "MinimapCluster.ZoneTextButton MinimapCluster.Tracking MinimapCluster.MinimapContainer.PlayerCoords "
                .. "MinimapCluster.DielFrame AddonCompartmentFrame MinimapCluster.IndicatorFrame.MailFrame QueueStatusButton"
        end
        return "GameTimeFrame TimeManagerClockButton " .. specific
    end

    local function ControlPaths()
        local result = {}
        for name in buttons.ControlNames():gmatch("%S+") do
            result[name] = {resolve = A.FramePath.SavedResolver(name)}
        end
        return result
    end

    -- QueueStatusButton is normally a UIParent child. An Edit Mode layout
    -- may already put it under the cluster, where the normal walk suffices.
    local function OutsideCluster(region)
        for _ = 1, 24 do
            if not readable(region) then return false end
            if A.RegionAccess.IsReserved(region) then return region == UIParent end
            if A.MinimapVisibility.IsMap(region) then return false end
            region = region:GetParent()
        end
        return false
    end

    local function DiscoverControls()
        for name, slot in pairs(paths) do
            local region, problem = slot.resolve()
            -- A forbidden leaf may still be the same control. Keep its saved
            -- opacity while unreadable, but retire a genuinely replaced slot.
            if problem == A.FramePath.Unreadable and slot.region and not readable(slot.region) then
                region = slot.region
            elseif not A.FramePath.IsManageable(region) or A.MinimapVisibility.IsMap(region) then
                region = nil
            end
            if slot.region ~= region then
                if slot.region then
                    local entry = entries[slot.region]
                    if entry then Drop(slot.region, entry) end
                    A.Mouseover.Invalidate()
                end
                slot.region = region
                if region then Remember(region, true, name) end
            end
        end
        local queue = paths.QueueStatusButton
        external = nil
        if queue and queue.region then
            local ok, outside = pcall(OutsideCluster, queue.region)
            if ok and outside then external = queue.region end
        end
    end

    function buttons.Discover(layoutOnly)
        if icons and not layoutOnly then provider.Start(Remember) end
        if controls then DiscoverControls() end
    end

    -- Hand off the original opacity before a separate record captures its base.
    function buttons.Release(button)
        local entry = entries and entries[button]
        if entry then
            pcall(function() Release(button, entry, Reason(button, entry)) end)
            entry.reason = "managed"
        end
    end

    local function Enable(region, key)
        if not entries then
            entries, inside, factor, dirty = {}, false, 0, false
            A.FrameFeatures.hoverGroup = buttons
        end
        if key == "minimapControls" then
            controls, paths = region, ControlPaths()
            DiscoverControls()
        else
            icons = region
            provider.Start(Remember)
        end
        -- Either source can be configured on either record. Prefer map timing.
        if not owner or region == _G.Minimap then owner = region end
        A.Mouseover.Invalidate()
    end

    local function Disable(key)
        local dropControls = key == "minimapControls"
        if dropControls then
            controls, paths, external = nil, nil, nil
        else
            provider.Stop()
            icons = nil
        end
        for button, entry in pairs(entries) do
            if (entry.control == true) == dropControls then
                Drop(button, entry)
            end
        end
        owner = icons or controls
        if not owner then
            A.FrameFeatures.hoverGroup = nil
            remaining = nil
            motion.Cancel(buttons)
            entries, inside, factor, dirty = nil, nil, nil, nil
        end
        A.Mouseover.Invalidate()
    end

    function buttons.HoverTarget(region)
        return rawequal(region, _G.Minimap) or (controls and (rawequal(region, _G.MinimapCluster) or region == external))
    end

    function buttons.Active() return entries ~= nil and next(entries) ~= nil end

    -- An instant change is a group boundary, even for icons skipped on
    -- the previous pass. Motion still cancels any delayed or active fade.
    local function PaintBoundary(_, value)
        return Paint(nil, value)
    end

    local function Timing()
        local settings = Kong_Frames[owner]
        return settings.Mouseover or settings.TriggerDefaults
    end

    -- Controls can be siblings of the hidden container or live on UIParent.
    -- Unknown ancestry keeps normal timing. Never infer ownership from alpha.
    local function Below(button, target)
        for _ = 1, 24 do
            if not readable(button) or A.RegionAccess.IsReserved(button) then return false end
            if button == target then return true end
            button = button:GetParent()
        end
        return false
    end

    -- Partition once per confirmed hide. Keep one shared clock for survivors
    -- and rejoin at its current opacity on a quick reversal.
    local function Partition()
        local target = A.NativeVisibility.HiddenTarget(A.MinimapVisibility.Owner())
        if not target then return end
        -- Reason rechecks every icon's direct map parent before writing.
        -- Validate their common chain once. Controls need individual walks.
        local valid, under = pcall(Below, _G.Minimap, target)
        local survivors
        for button, entry in pairs(entries) do
            local ok, hidden = valid, under
            if entry.control then ok, hidden = pcall(Below, button, target) end
            if not ok or not hidden then
                survivors = survivors or {}
                survivors[button] = entry
            end
        end
        remaining = survivors
        if not remaining then factor = inside and 1 or 0 end
        return true
    end

    function buttons.Settle(region)
        if inside or remaining or region ~= A.MinimapVisibility.Owner() or not motion.IsRunning(buttons) then return end
        if not Partition() then return end
        if not remaining then motion.Cancel(buttons) end
        Paint(nil, factor)
    end

    local function Transition(hit, timing)
        local target = hit and 1 or 0
        local duration = hit and timing.secondsIn or timing.secondsOut
        local delay = hit and 0 or timing.secondsTillOut
        -- A queue hover can enter the group while the cluster stays hidden.
        -- Prepare its descendants once at the requested endpoint either way.
        inside, remaining = hit, nil
        if (duration > 0 or delay > 0) and Partition() and not remaining then
            delay = 0
        end
        local span = math.abs(target - factor) * duration
        local writer = Paint
        if not dirty and span == 0 and delay == 0 then
            writer = PaintBoundary
        else
            -- Newly discovered icons and delayed starts need the current
            -- factor before the first changing step.
            Paint(nil, factor)
            dirty = nil
        end
        motion.Start(buttons, factor, target, span, delay, nil, writer)
    end

    -- A successful edit can precede the next mouse sample by less than
    -- one tick. Cancel a superseded deadline before it can fire.
    function buttons.RefreshTiming()
        local delay = motion.PendingDelay(buttons)
        if not delay then return end
        local timing = Timing()
        if timing.secondsTillOut == delay then return end
        Transition(false, timing)
        return true
    end

    -- A forced sample also covers an owner change outside the editor.
    function buttons.Sample(hit, forced)
        hit = hit or A.MinimapVisibility.Hovered() == true
        if not owner or not (forced or dirty or hit ~= inside) then return end
        if hit ~= inside then
            Transition(hit, Timing())
        elseif hit or not buttons.RefreshTiming() then
            if remaining and dirty then
                remaining = nil
                if Partition() and not remaining then motion.Cancel(buttons) end
            end
            Paint(nil, factor)
            dirty = nil
        end
    end

    -- Only expose zeros applied to a previously visible local alpha.
    function buttons.Faded(region)
        local entry = entries and entries[region]
        return entry ~= nil and not entry.reason and entry.last == 0 and entry.base > 0
    end

    -- Inspect names only when the editor asks. Registry or control names
    -- are safe fallbacks even if a member is no longer readable.
    local function MemberName(button, entry)
        if readable(button) then
            local ok, name = pcall(button.GetName, button)
            if ok and not secret(name) and type(name) == "string" and name ~= "" then return name end
        end
        return entry.name
    end

    -- Each switch may belong to a different record. An omitted key keeps
    -- the combined counts for callers inspecting the whole group.
    function buttons.Status(region, key)
        if not owner or not region or (region ~= icons and region ~= controls) then return end
        local control = key == "minimapControls"
        if key and (control and region ~= controls or not control and region ~= icons) then return end
        local linked, skipped, reasons = 0, 0, {}
        local details = key and {}
        for button, entry in pairs(entries) do
            if not key or control == (entry.control == true) then
                local reason = entry.reason
                if reason then
                    skipped = skipped + 1
                    reasons[reason] = (reasons[reason] or 0) + 1
                    if details then
                        details[#details + 1] = {name = MemberName(button, entry), reason = reason}
                    end
                else
                    linked = linked + 1
                end
            end
        end
        return linked, skipped, reasons, details
    end

    A.FrameFeatures.Register("minimapButtons", Applies, Enable, Disable)
    A.FrameFeatures.Register("minimapControls", Applies, Enable, Disable)
end
