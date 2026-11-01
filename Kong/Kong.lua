local	_G, assert, ipairs, loadstring, math, next, pairs, pcall, print, setmetatable, string, table, tonumber, tostring, type, xpcall
=		_G, assert, ipairs, loadstring, math, next, pairs, pcall, print, setmetatable, string, table, tonumber, tostring, type, xpcall
local	CreateFrame, debugstack, GetMouseFoci, GetMouseFocus, GetRealmName, GetTime, hooksecurefunc, IsAddOnLoaded, StaticPopup_Show, strsplit, UnitName, WOW_PROJECT_CLASSIC, WOW_PROJECT_ID, WOW_PROJECT_MAINLINE
=		CreateFrame, debugstack, GetMouseFoci, GetMouseFocus, GetRealmName, GetTime, hooksecurefunc, IsAddOnLoaded, StaticPopup_Show, strsplit, UnitName, WOW_PROJECT_CLASSIC, WOW_PROJECT_ID, WOW_PROJECT_MAINLINE


local N, A = ... -- Addon (N)ame, (A)ddon Table
local R = A.CLASSES -- Class (R)epository


local FADER = R.Fader.construct()

-- Fading a protected Blizzard frame while in combat is never attempted.
-- Pending results are recalculated after PLAYER_REGEN_ENABLED.
local function IsUnsafeRegion(region)
    if not region then return true end
    if region.IsForbidden then
        local ok, forbidden = pcall(region.IsForbidden, region)
        if not ok or forbidden then return true end
    end
    if InCombatLockdown() and region.IsProtected then
        local ok, protected = pcall(region.IsProtected, region)
        if not ok or protected then return true end
    end
    return false
end

local function SafeGetAlpha(region)
    if IsUnsafeRegion(region) then return nil end
    local ok, alpha = pcall(region.GetAlpha, region)
    if not ok or (issecretvalue and issecretvalue(alpha))
       or type(alpha) ~= "number" then return nil end
    return alpha
end

local function SafeSetAlpha(region, alpha)
    if IsUnsafeRegion(region) then return false end
    if (issecretvalue and issecretvalue(alpha)) or type(alpha) ~= "number" then
        return false
    end
    return pcall(region.SetAlpha, region, math.max(0, math.min(1, alpha)))
end

local pendingRestores = setmetatable({}, {__mode = "k"})
local function SafeRestore(region)
    if not SafeSetAlpha(region, 1) then pendingRestores[region] = true end
end

FADER.canApply = function(region) return not IsUnsafeRegion(region) end
FADER.onBlocked = function(region) end -- recalculated on leaving combat


BINDING_HEADER_KONG = "Kong Automatic UI Hider"
BINDING_NAME_KONG_ENABLE = "Enable UI Fading"
BINDING_NAME_KONG_DISABLE = "Disable UI Fading"
BINDING_NAME_KONG_TOGGLE = "Toggle UI Fading On/Off"
BINDING_NAME_KONG_CONFIG = "Open Config GUI"
local VERSION = "2.0.0-rc7"
local SCHEMA_VERSION = 2

Kong_Frames = {}
Kong_Profiles = {}

local lastMouseFocus = nil
local lastMouseStart = nil

local CANNOT_SAVE = "Nameless frames cannot be saved."
local PROFILE_RESET = "Current profile %q has been reset."
local WELCOME = "New character detected. Type |cFF33FF99/Kong|r to configure."

StaticPopupDialogs["KONG_RESET"] = {
	text = "Are you sure you want to delete all settings from the Kong profile \"%s\"?",
	button1 = "Reset",
	button2 = CANCEL,
	OnAccept = function(self)

		Kong_Unload()
		Kong_Profiles[Kong_Settings.profile] = nil
		A.LoadSettings()

		Kong_Info(PROFILE_RESET, Kong_Settings.profile)
	end,
	showAlert = 1,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

-- The defaults for all triggers
local TriggerDefaults = {
	secondsIn = .2,
	secondsOut = 1,
	secondsTillOut = 0,
	alphaIn = 1,
	alphaOut = 0,
}

function Kong_Error(str, ...)
	print("|cFFFF2222Kong Error:|r "..string.format(str, ...))
end

function Kong_Warning(str, ...)
	print("|cFFFF9922Kong Warning:|r "..string.format(str, ...))
end

function Kong_Info(str, ...)
	print("|cFF33FF99Kong:|r "..string.format(str, ...))
end

local LibUSC = LibStub("LibUserSpecifiedConditions", true)
if not LibUSC then
	Kong_Error("Kong does not appear to have been installed correctly. Note: A full restart of "
			 .."World of Warcraft is required when upgrading from a previous version of Kong.")
	return
end

-- Dummy condition
local MouseoverTypeName = "Frame has Mouse Focus"
LibUSC:RegisterParameter(MouseoverTypeName, {
	type = "Truth",
	isHidden = true,
	value = false,
})

-- Compatibility stub for profiles created by Kong 1.6a. Never override
-- frame methods or call Hide()/Show(): both can taint protected UI.
function Kong_OverrideAlpha(region, override)
    return false
end

-- UI version compatibility: no combat mutations of protected frames,
-- and never use a secret alpha for fade arithmetic.
function Kong_Fade(region, fromAlpha, toAlpha, duration, startDelay)
    if not Kong_Settings or not Kong_Settings.enabled then return end
    if KongConfig and KongConfig:IsShown() then return end
    local alpha = SafeGetAlpha(region)
    if alpha == nil then return end
    if type(toAlpha) ~= "number" then return end
    if not (duration and duration >= 0 and duration < math.huge) then duration = 0 end
    R.Fader.fade(FADER, region, alpha, math.max(0, math.min(1, toAlpha)),
                 duration, nil, math.max(0, startDelay or 0))
end

local function Speed(fromAlpha, toAlpha, seconds)
    if type(fromAlpha) ~= "number" or type(toAlpha) ~= "number" then return 0 end
    if type(seconds) ~= "number" or seconds <= 0 then return math.huge end
    local delta = math.abs(fromAlpha - toAlpha)
    return delta == 0 and 0 or delta / seconds
end

local function FadeDuration(fromAlpha, toAlpha, speed)
    if fromAlpha == toAlpha or speed == 0 or speed == math.huge then return 0 end
    return math.abs(fromAlpha - toAlpha) / speed
end

function A.FadeIn(region, condition)
	condition.refs = condition.refs + 1
	if ( condition.refs == 1 ) then
		A.CalculateFadeIn(region)
	end
end

function A.CalculateFadeIn(region)
	local setting = Kong_Frames[region]
	if not setting then return end
    local currentAlpha = SafeGetAlpha(region)
    if currentAlpha == nil then return end
	local chosenTrigger
	
	-- NOTE: choose the trigger with the highest alpha, with the fastest speed
	for i, trigger in ipairs(setting) do
		if ( trigger.refs > 0 ) then
			chosenTrigger = chosenTrigger or trigger
			
			local speed = Speed(trigger.alphaIn, trigger.alphaOut, trigger.secondsIn)
			local otherSpeed = Speed(chosenTrigger.alphaIn, chosenTrigger.alphaOut, chosenTrigger.secondsIn)
			
			if ( trigger.alphaIn > chosenTrigger.alphaIn or (trigger.alphaIn == chosenTrigger.alphaIn and speed > otherSpeed) ) then
				chosenTrigger = trigger
			end
		end
	end
	
	if ( chosenTrigger ~= nil ) then
		local endAlpha = chosenTrigger.alphaIn
		local speed = Speed(chosenTrigger.alphaIn, chosenTrigger.alphaOut, chosenTrigger.secondsIn)
		local duration = FadeDuration(currentAlpha, endAlpha, speed)
		
		Kong_Fade(region, currentAlpha, endAlpha, duration)
	end
end

function A.FadeOut(region, condition)
	condition.refs = condition.refs - 1
	assert(condition.refs >= 0, "ref < 0 for region: " .. tostring(region:GetName() or region))
	if ( condition.refs == 0 ) then
        local alpha = SafeGetAlpha(region)
        local speed = Speed(condition.alphaIn, condition.alphaOut, condition.secondsOut)
        local displacement = (alpha and speed > 0 and speed < math.huge)
            and math.abs(condition.alphaIn - alpha) / speed or 0
        condition.lastFadeTime = GetTime() + displacement
		Kong_CalculateFadeOut(region)
	end
end

function Kong_CalculateFadeOut(region)
    local setting = Kong_Frames[region]
    if not setting then return end
    local currentAlpha = SafeGetAlpha(region)
    if currentAlpha == nil then return end
	local endAlpha = setting.TriggerDefaults.alphaOut
	local duration = 0
	local delay = setting.TriggerDefaults.secondsTillOut
	local chosenTrigger

	for i, trigger in ipairs(setting) do
		if ( trigger.refs > 0 ) then
			if ( trigger.alphaIn >= currentAlpha ) then return end

			endAlpha = math.max(endAlpha, trigger.alphaIn)
		elseif ( trigger.lastFadeTime ~= nil ) then
			chosenTrigger = chosenTrigger or trigger

			local now = GetTime()
			local sinceTrue = now - trigger.lastFadeTime
			local otherSinceTrue = now - chosenTrigger.lastFadeTime
			
			local speed = Speed(trigger.alphaOut, trigger.alphaIn, trigger.secondsOut)
			local otherSpeed = Speed(chosenTrigger.alphaOut, chosenTrigger.alphaIn, chosenTrigger.secondsOut)

			if ( sinceTrue < otherSinceTrue or (sinceTrue == otherSinceTrue and speed < otherSpeed) ) then
				chosenTrigger = trigger
			end
		end
	end

	if ( chosenTrigger ~= nil ) then
		local speed = Speed(chosenTrigger.alphaOut, chosenTrigger.alphaIn, chosenTrigger.secondsOut)
		duration = FadeDuration(currentAlpha, endAlpha, speed)
		delay = chosenTrigger.secondsTillOut
	end

	Kong_Fade(region, currentAlpha, endAlpha, duration, delay)
end

function Kong_FindGlobalIndex(region)
	local name = region:GetName()
	
	if ( name ) then
		return '["' .. name .. '"]'
	end
	
	for k, v in pairs(_G) do
		if ( v == region ) then
			local keyType = type(k)
			if ( keyType == "string" ) then
				return '["' .. k .. '"]'
			elseif ( keyType == "number" or keyType == "boolean" ) then
				return "[" .. tostring(k) .. "]"
			end
		end
	end
	
    if region.GetChildren then
        for _, child in ipairs({region:GetChildren()}) do
            name = Kong_FindGlobalIndex(child)
            if name then return name .. ":GetParent()" end
        end
    end
end

function A.CreateTrigger(Frame)

	local Trigger = {}
	setmetatable(Trigger, {__index = Kong_Frames[Frame].TriggerDefaults or TriggerDefaults})

	if Kong_Frames[Frame].TriggerDefaults then
		Trigger.refs = 0
	else
		Trigger.Frame = Frame
	end

	return Trigger
end

function Kong_RegisterFrame(region)
	Kong_Frames[region] = {}
	local index = Kong_FindGlobalIndex(region)
	if ( index ~= nil ) then
		Kong_Frames[region].index = index
	else
		Kong_Frames[region].index = {}
		Kong_Warning(CANNOT_SAVE)
	end
	Kong_Frames[region].version = VERSION
	Kong_Frames[region].TriggerDefaults = A.CreateTrigger(region)
	Kong_Frames[region].Mouseover = Kong_AddTrigger(region, LibUSC:Create("Condition", LibUSC:Create(MouseoverTypeName)))
	Kong_AddTrigger(region, LibUSC:Create("Condition", LibUSC:Create("Unit in Combat")))
end

function Kong_UnregisterFrame(region)
    if not Kong_Frames[region] then return end
    R.Fader.stopFade(FADER, region)
	for i = #Kong_Frames[region], 1, -1 do
		Kong_RemoveTrigger(region, Kong_Frames[region][i])
	end
    SafeRestore(region)
    local index = Kong_Frames[region].index
	for name, group in pairs(Kong_Settings.Groups) do
		if ( group[index] ~= nil ) then
			group[index] = nil
			if ( next(group) == nil ) then
				Kong_Settings.Groups[name] = nil
			end
		end
	end
	Kong_Frames[region] = nil
end

function A.OnConditionStateChange(region, trigger)
    if not Kong_Frames[region] or trigger.Condition.paused then return end
    local isMet = not not trigger.Condition:IsMet()
    -- Re-evaluating an unchanged result after a pause must not increment
    -- or decrement the reference counter a second time.
    if trigger.conditionActive == isMet then return end
    trigger.conditionActive = isMet
    if isMet then
        A.FadeIn(region, trigger)
    else
        A.FadeOut(region, trigger)
    end
end

function Kong_AddTrigger(region, condition)
	local trigger = A.CreateTrigger(region)
	trigger.Condition = condition
    trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger)
    table.insert(Kong_Frames[region], trigger)
    trigger.conditionActive = false
    if not trigger.Condition.paused and trigger.Condition:IsMet() then
        trigger.conditionActive = true
        A.FadeIn(region, trigger)
    end
	return trigger
end

function Kong_RemoveTrigger(region, trigger)
    if trigger.conditionActive and trigger.refs > 0 then
        A.FadeOut(region, trigger)
    end
	trigger.Condition:RemoveListener(A.OnConditionStateChange)
	LibUSC:Deflate(trigger.Condition)
	for i, v in ipairs(Kong_Frames[region]) do
		if ( v == trigger ) then
			table.remove(Kong_Frames[region], i)
			break
		end
	end
end

function Kong_AddFrameToGroup(region, name)
	Kong_Settings.Groups[name] = Kong_Settings.Groups[name] or {}
	local group = Kong_Settings.Groups[name]
	local index = Kong_Frames[region].index
	if ( group[index] == nil ) then
		group[index] = region
		return true
	end
end

function Kong_RemoveFrameFromGroup(region, name)
	local group = Kong_Settings.Groups[name]
	local index = Kong_Frames[region].index
	if ( group ~= nil and group[index] ~= nil ) then
		group[index] = nil
		if ( next(group) == nil ) then
			Kong_Settings.Groups[name] = nil
		end
		return true
	end
end

function A.Enable()
	Kong_Settings.enabled = true
	for Frame in pairs(Kong_Frames) do
		Kong_CalculateFadeOut(Frame)
	end
end

function A.Disable()
    for Frame in pairs(Kong_Frames) do
        R.Fader.stopFade(FADER, Frame)
        SafeRestore(Frame)
    end
    Kong_Settings.enabled = false
end

function Kong_RenameFrame(region, newIndex)
	local index = Kong_Frames[region].index
	for name, group in pairs(Kong_Settings.Groups) do
		if ( group[index] ~= nil ) then
			group[index] = nil
			group[newIndex] = region
		end
	end
	Kong_Frames[region].index = newIndex
end

local function DeepCopySaved(source, seen)
    if type(source) ~= "table" then
        if type(source) == "function" or type(source) == "userdata" then return nil end
        return source
    end
    seen = seen or {}
    if seen[source] then return seen[source] end
    local copy = {}
    seen[source] = copy
    for key, value in pairs(source) do
        if key ~= "loader" and key ~= "_legacyBackup" then
            local savedKey, savedValue = DeepCopySaved(key, seen), DeepCopySaved(value, seen)
            if savedKey ~= nil and savedValue ~= nil then copy[savedKey] = savedValue end
        end
    end
    return copy
end

local function PrepareProfile(profile)
    profile.Frames = profile.Frames or {}
    profile.Groups = profile.Groups or {}
    if not profile.schemaVersion or profile.schemaVersion < SCHEMA_VERSION then
        if not profile._legacyBackup then
            profile._legacyBackup = DeepCopySaved(profile)
            profile._legacyBackup.schemaVersion = nil
        end
        profile.schemaVersion = SCHEMA_VERSION
    end
end

function A.LoadSettings()
	if ( Kong_Initialized ) then return end
	Kong_Initialized = true
	
	if ( not Kong_Settings or not Kong_Settings.profile ) then
		local playerName = string.lower( UnitName("player") )
		local playerServer = string.lower( string.gsub(GetRealmName(), " ", "_") )
		local profileName = playerName .. "_of_" .. playerServer
		
		Kong_Settings = {
			profile = profileName,
			enabled = true,
		}
	end

	Kong_Settings.profile = string.gsub(Kong_Settings.profile, " ", "_")
	
	if ( not Kong_Profiles[Kong_Settings.profile] ) then
		Kong_Profiles[Kong_Settings.profile] = {
			Frames = {},
			Groups = {},
		}
	end
	
    local profile = Kong_Profiles[Kong_Settings.profile]
    PrepareProfile(profile)
    setmetatable(Kong_Settings, {__index = profile})

    profile.version = VERSION

	A.LoadFrames()

	if ( not Kong_Settings.enabled ) then
	   Kong_Warning("Kong is currently disabled. Use |cFF33FF99/kong toggle|r to enable it.")
	end
end

function A.LoadFrames()
	for i = #Kong_Settings.Frames, 1, -1 do
		local setting = Kong_Settings.Frames[i]
		
        if type(setting.index) ~= "string" then
            setting.loader = nil
        elseif not setting.loader then
            setting.loader = loadstring("return _G" .. setting.index)
        end

		local isFound, region = pcall(setting.loader)

		if (
				isFound
				and region
				and type(region.IsObjectType) == "function"
				and region:IsObjectType("Region") -- make sure it is a region; ticket #5
				and not Kong_Frames[region]
		) then
            setting.loader = nil
            Kong_Frames[region] = setting

			setmetatable(setting.TriggerDefaults, {__index = TriggerDefaults})
			setting.TriggerDefaults.Frame = region
			
			if ( setting.overrideAlpha ) then
				Kong_OverrideAlpha(region, true)
			end
			
            local ok, err = pcall(function()
                for _, trigger in ipairs(setting) do
                    setmetatable(trigger, {__index = setting.TriggerDefaults})
                    trigger.refs = 0
                    trigger.conditionActive = false
                    LibUSC:Inflate(trigger.Condition)
                    trigger.Condition:AddListener(A.OnConditionStateChange, region, trigger)
                    if trigger.Condition.Parameters[1]
                       and MouseoverTypeName == trigger.Condition.Parameters[1]:GetName() then
                        setting.Mouseover = trigger
                    end
                end
            end)
            if not ok then
                Kong_Warning("Frame configuration kept for recovery: %s", tostring(err))
                Kong_Frames[region] = nil
            else
                table.remove(Kong_Settings.Frames, i)
                if not setting.Mouseover then
                    setting.Mouseover = Kong_AddTrigger(region,
                        LibUSC:Create("Condition", LibUSC:Create(MouseoverTypeName)))
                end

			if ( Kong_Settings.enabled ) then
				Kong_CalculateFadeOut(region)
			end
			
            for _, trigger in ipairs(setting) do
                if not trigger.Condition.paused and trigger.Condition:IsMet() then
                    trigger.conditionActive = true
                    A.FadeIn(region, trigger)
                end
            end
			
			for name, group in pairs(Kong_Settings.Groups) do
				if ( group[setting.index] ) then
					for i = 1, group[setting.index] do
						A.FadeIn(region, setting.Mouseover)
					end
					group[setting.index] = region
				end
            end
            end -- successful inflation
        end
    end
end

function Kong_Unload()
    for region, settings in pairs(Kong_Frames) do
        R.Fader.stopFade(FADER, region)
        SafeRestore(region)
		
		for i, trigger in ipairs(settings) do
            trigger.refs = nil
            trigger.conditionActive = nil
            trigger.lastFadeTime = nil
			trigger.Condition:RemoveListener(A.OnConditionStateChange)
			LibUSC:Deflate(trigger.Condition)
		end
		
		settings.loader = nil
		settings.Mouseover = nil
		settings.TriggerDefaults.Frame = nil
		
		Kong_Frames[region] = nil
		if ( type(settings.index) ~= "table" ) then
			table.insert(Kong_Settings.Frames, settings)
		end
	end
	
	
	for name, group in pairs(Kong_Settings.Groups) do
		for index in pairs(group) do
			group[index] = 0
		end
	end
	
	Kong_Frames = {}
	lastMouseFocus = nil
	lastMouseStart = nil
	Kong_Initialized = false
end

function A.FindFirstTrackedRegion(region)
	while ( region ~= nil and Kong_Frames[region] == nil ) do
        region = (not region.IsForbidden or not region:IsForbidden()) and region:GetParent() or nil
	end
	return region
end

function A.ForEachTrackedRegion(region, func, ...)
	while ( region ~= nil ) do
		if ( Kong_Frames[region] ~= nil ) then func(region, ...) end
        region = (not region.IsForbidden or not region:IsForbidden()) and region:GetParent() or nil
	end
end

function A.MouseoverRegionFader(region, func, additive)
	local settings = Kong_Frames[region]
	for name, group in pairs(Kong_Settings.Groups) do
		if ( group[settings.index] ~= nil ) then
			for index, groupRegion in pairs(group) do
				if type(groupRegion) == "number" then
					group[index] = groupRegion + additive
				elseif Kong_Frames[groupRegion] and Kong_Frames[groupRegion].Mouseover then
					func(groupRegion, Kong_Frames[groupRegion].Mouseover)
				end
			end
		end
	end
	func(region, settings.Mouseover)
end

local FRAME_FIND_PERIOD = 1.0
local frameFindTimer = 0

function A.OnUpdate(self, elapsed)
	frameFindTimer = frameFindTimer - elapsed
	if frameFindTimer <= 0 then
		frameFindTimer = FRAME_FIND_PERIOD
		A.LoadFrames()
	end

	local mouseFocus
	if ( GetMouseFocus ~= nil ) then
		mouseFocus = GetMouseFocus()
	else
        local foci = GetMouseFoci and GetMouseFoci()
        mouseFocus = foci and foci[1]
	end
	if ( mouseFocus ~= lastMouseFocus ) then
		local mouseStart = mouseFocus ~= nil and A.FindFirstTrackedRegion(mouseFocus) or nil
		if ( mouseStart ~= lastMouseStart ) then
			if ( mouseStart ~= nil ) then
				A.ForEachTrackedRegion(mouseStart, A.MouseoverRegionFader, A.FadeIn, 1)
			end
			if ( lastMouseStart ~= nil ) then
				A.ForEachTrackedRegion(lastMouseStart, A.MouseoverRegionFader, A.FadeOut, -1)
			end
			lastMouseStart = mouseStart
		end
		lastMouseFocus = mouseFocus
	end
end

function A.OnEvent(self, event, arg1, ...)

	if event == "ADDON_LOADED" then
		if arg1 == "Kong" and not Kong_Settings then
			Kong_Info(WELCOME)
		end
    elseif event == "PLAYER_REGEN_DISABLED" then
        for region in pairs(Kong_Frames) do
            if IsUnsafeRegion(region) then R.Fader.stopFade(FADER, region) end
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        for region in pairs(pendingRestores) do
            if SafeSetAlpha(region, 1) then pendingRestores[region] = nil end
        end
        for region in pairs(Kong_Frames) do
            if Kong_Settings.enabled then
                A.CalculateFadeIn(region)
                Kong_CalculateFadeOut(region)
            else
                SafeSetAlpha(region, 1)
            end
        end
    elseif event == "PLAYER_LOGIN" then

		A.LoadSettings()
		
		hooksecurefunc("CreateFrame", function() frameFindTimer = 0; end)
		KongUIFader:SetScript("OnUpdate", A.OnUpdate)
	elseif event == "PLAYER_LOGOUT" then
		xpcall(Kong_Unload, function(message) Kong_Settings.error = message.."\n"..debugstack() end)
	end
end

-- The event receiver frame
KongUIFader = CreateFrame("Frame")
KongUIFader:SetScript("OnEvent", A.OnEvent)

KongUIFader:RegisterEvent("ADDON_LOADED")
KongUIFader:RegisterEvent("PLAYER_LOGIN")
KongUIFader:RegisterEvent("PLAYER_REGEN_DISABLED")
KongUIFader:RegisterEvent("PLAYER_REGEN_ENABLED")
KongUIFader:RegisterEvent("PLAYER_LOGOUT")