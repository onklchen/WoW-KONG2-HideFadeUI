-- One inspection per request. No background sampling, stack walks or hooks.
local _, UI = ...
local api = UI.Model.api
local secret = api.Conditions.IsSecretValue

local function Read(frame, key)
    if not api.CanReadRegion(frame) then return end
    local ok, value = pcall(frame[key], frame)
    if ok and not secret(value) then return value end
end

local function Name(frame)
    local name = Read(frame, "GetName")
    if type(name) == "string" and name ~= "" then return (name:gsub("|", "||")) end
    return "Unnamed frame"
end

local function Percent(value)
    if type(value) ~= "number" then return "unavailable" end
    return string.format("%.1f%%", value * 100)
end

local function MethodSource(frame)
    if type(issecurevariable) ~= "function" or not C_AddOns or type(C_AddOns.IsAddOnLoaded) ~= "function" then return end
    local ok, secure, name = pcall(issecurevariable, frame, "SetAlpha")
    if not ok or secret(secure) or secure ~= false or secret(name) or type(name) ~= "string"
        or not name:match("^[%w_!%-]+$") or name == "Kong" or name == "KongConfig" then return end
    local valid, loaded = pcall(C_AddOns.IsAddOnLoaded, name)
    if valid and not secret(loaded) and loaded then return name end
end

-- Recheck the stored identity only on request. A failed read does not prove
-- that a pooled frame was replaced. Never retarget a saved entry here.
local function CheckPath(entry, Note)
    local path = entry.index
    if secret(path) then return end
    if type(path) == "table" then
        Note("This frame is managed for this session only. Use Edit persistence path to choose a stable name.")
    elseif type(path) == "string" then
        local current = api.ResolvePath(path)
        if not current then
            Note("The frame path cannot be resolved right now. Check it when the window is available.")
        elseif not rawequal(current, entry.region) then
            Note("The path now points to a different frame. Check Edit persistence path before saving.")
        end
    end
end

local function CheckControl(frame, alpha, Note)
    local expected, displaced, base = api.OpacityState(frame)
    local owner = api.PartOwner(frame)
    local linked = api.PartCount(frame)
    if not api.Enabled() then Note("Kong is switched off.")
    elseif owner then Note("Linked to " .. Name(owner) .. ". Check the linked parts settings on that frame.")
    elseif not api.Registered(frame) then Note("Kong has no applied rules for this frame.")
    elseif api.IsDisabled(frame) then Note("Management is off for this frame.")
    elseif api.RelationshipOption(frame) == "minimapButtons" then
        Note("The minimap supports hiding without fading. Check Hide Instead of Fade under Behavior.")
    elseif api.UsesLinkedPartyFade(frame) then Note("The party layout controls this frame.")
    elseif api.UsesNativeRangeFade(frame) then Note("Blizzard controls its range fade.")
    else
        if api.IsPreview() then Note("The editor can reveal this frame. These values show the live preview.") end
        if type(base) == "number" and base < .999 then Note("Last known outside opacity " .. Percent(base) .. ".") end
        local restricted = api.HasSecretDisplay(frame)
        local changed = type(alpha) == "number" and type(expected) == "number" and not api.SameAlpha(alpha, expected)
        if changed then
            Note("Kong last set " .. Percent(expected) .. ". The current value differs.")
        elseif displaced then
            Note("Opacity changed after Kong set it. The source is unknown.")
        end
        if restricted then
            Note("A restricted rule can control the display. Linked parts only follow readable fades.")
        elseif changed or displaced then
            Note("Check other fades or animations. For repeated changes to local opacity, try Override Alpha Control under Behavior. It cannot prevent hiding or stop animations.")
        end
        if linked > 0 then Note("Number of directly linked parts " .. linked .. ".") end
        local status = api.HideStatus(frame)
        if status then Note(status) end
    end
end

-- Explain the frame's own opacity and the effect of its ancestors separately.
-- A mismatch with Kong's last write does not identify who changed the value.
function UI.VisibilityReport(entry)
    local frame = entry.region
    if not api.CanReadRegion(frame) then
        return "This frame is missing or restricted. Open the window that contains it and try again."
    end
    local alpha, effective = Read(frame, "GetAlpha"), Read(frame, "GetEffectiveAlpha")
    local lines = {Name(frame) .. "\nOpacity " .. Percent(alpha) .. "   •   Effective " .. Percent(effective)}
    local function Note(text) lines[#lines + 1] = text end
    local notice = UI.Compatibility.FrameNotice(frame, entry.index)
    if notice then Note(notice) end
    CheckPath(entry, Note)
    CheckControl(frame, alpha, Note)
    if Read(frame, "IsShown") == false then
        Note("The frame itself is hidden. Check Always Hidden and whether the frame should currently be shown.")
    end
    local current, inherited, hidden = frame, true, false
    for _ = 1, 24 do
        -- Ignoring parent alpha stops opacity inheritance. Still check higher parents for hiding.
        if inherited and Read(current, "IsIgnoringParentAlpha") then
            Note(Name(current) .. " ignores parent opacity. A hidden parent can still hide it.")
            inherited = false
        end
        local parent = Read(current, "GetParent")
        if not parent or parent == current then break end
        if not api.CanReadRegion(parent) then Note("A parent cannot be inspected."); break end
        if not hidden and Read(parent, "IsShown") == false then
            Note("Hidden parent " .. Name(parent) .. ". Check the parent's visibility rules before changing this frame.")
            hidden = true
        end
        local opacity = Read(parent, "GetAlpha")
        if inherited and type(opacity) == "number" and opacity < .999 then
            Note("Parent " .. Name(parent) .. " reduces opacity to " .. Percent(opacity) .. ". Check the parent's fade settings.")
        end
        current = parent
    end
    local text = frame.FontStringContainer
    if api.CanReadRegion(text) then
        local opacity = Read(text, "GetAlpha")
        if type(opacity) == "number" and opacity < .999 then Note("Chat text opacity is " .. Percent(opacity) .. ".") end
    end
    local source = MethodSource(frame)
    if source then
        Note(source .. " modified the opacity method. This does not identify who last changed the opacity.")
    else
        Note("Opacity alone cannot identify the addon responsible.")
    end
    return table.concat(lines, "\n\n")
end

function UI.CheckVisibility(entry)
    local ok, message = pcall(UI.VisibilityReport, entry)
    UI.Controls.Message("Check visibility", ok and message or "This frame cannot be inspected right now.")
end
