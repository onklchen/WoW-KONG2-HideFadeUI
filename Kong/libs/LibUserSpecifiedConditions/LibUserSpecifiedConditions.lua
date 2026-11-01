local LibUSC = LibStub and LibStub:NewLibrary("LibUserSpecifiedConditions", 4)
if not LibUSC then return end -- no upgrade necessary

local pairs = _G.pairs;
local ipairs = _G.ipairs;
local active = setmetatable({}, {__mode = "k"})
local missingEvents = {}
local function InRestrictedCombat()
    return type(InCombatLockdown) == "function" and InCombatLockdown()
end
local function IsSecret(v)
    return type(issecretvalue) == "function" and issecretvalue(v)
end
-- Never perform arithmetic/comparisons on secret values, including outside combat.
-- A distinct marker is required: nil is a valid result for some conditions.
LibUSC.PAUSED = LibUSC.PAUSED or {}
LibUSC.IsSecretValue = IsSecret
local function IsSecretError(message)
    return type(message) == "string" and message:lower():find("secret", 1, true) ~= nil
end
local function ContainsSecret(...)
    for i = 1, select("#", ...) do
        if IsSecret(select(i, ...)) then return true end
    end
    return false
end

-- Preserve the original condition name in saved profiles. A missing implementation
-- stays editable as an inert placeholder rather than aborting the entire profile.
function LibUSC:MakePlaceholder(name, expectedType)
    if self.Parameters[name] then return end
    if type(expectedType) == "table" then expectedType = expectedType[1] end
    if not expectedType or expectedType == "Any" then expectedType = "Truth" end
    self:RegisterParameter(name, {
        type = expectedType, category = "Unavailable", isHidden = true,
        description = "Legacy condition unavailable on this client; original settings retained.",
        GetConfigString = function(self) return "Unavailable: " .. self.name end,
        Call = function(self) return self.value end,
        unavailable = true,
    })
end

function LibUSC:RefreshAll()
    local done = {}
    local function refresh(param)
        if done[param] then return end
        done[param] = true
        if param.Parameters then
            for _, child in ipairs(param.Parameters) do refresh(child) end
        end
        if param.Call and not param.unavailable then param:SetValue() end
    end
    for param in pairs(active) do refresh(param) end
end


-- Client Interface --------------------------------------------------------------------------------
function LibUSC:Create(name, ...) 
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    assert(self.Parameters[name], "Invalid name: "..name)
    
    local Parameter = {
        name = name,
    }
    
    if self.Parameters[name].ParameterTypes then
        Parameter.Parameters = {...}
    else
        Parameter.value = ...
    end
    
    self:Inflate(Parameter)
     
	if Parameter.Init then
		xpcall(function() Parameter:Init() end, geterrorhandler())
	end
    
    return Parameter
end

function LibUSC:Deflate(Param)
    assert(type(Param) == "table", "Bad param #1 (table expected, got "..tostring(Param)..")")
    assert(type(Param.name) == "string", "Name required, got "..tostring(Param.name)..")")
    --assert(getmetatable(Param), "Condition is already deflated")
    
    if Param.Events then
        for _, event in pairs(Param.Events) do
            self:UnregisterEvent(event, Param)
        end
    end
    
    self.UpdateListeners[Param] = nil
    active[Param] = nil
    
    Param.ValueListeners = nil
    Param.StructureListeners = nil

    if Param.Parameters then
    
        for _, Parameter in pairs(Param.Parameters) do
            self:Deflate(Parameter)
        end
    end
    
    if not Param.isUserEntered then
        Param.value = nil
    end
    
    setmetatable(Param, nil)
end

function LibUSC:Inflate(Param, expectedType)
    assert(type(Param) == "table", "Bad param #1 (table expected, got "..tostring(Param)..")")
    assert(type(Param.name) == "string", "Name required, got "..tostring(Param.name)..")")
    if not self.Parameters[Param.name] then self:MakePlaceholder(Param.name, expectedType) end

    if not getmetatable(Param) then
        setmetatable(Param, {__index=self.Parameters[Param.name]})
        active[Param] = true
        if Param.Events then
            for _, event in pairs(Param.Events) do
                self:RegisterEvent(event, Param)
            end
        end
        
        if Param.receivesUpdates then
            self.UpdateListeners[Param] = Param.updatePeriod
        end
        
        Param.ValueListeners = {}
        Param.StructureListeners = {}

        Param.Parameters = Param.Parameters or {}
        if Param.ParameterTypes then
            for i, paramType in ipairs(Param.ParameterTypes) do
                if not Param.Parameters[i] then
                    if paramType == "Any" then
                        Param.Parameters[i] = LibUSC:Create(
                            LibUSC:GetTypeDefault("Truth"):GetName())
                    else
                        Param.Parameters[i] = LibUSC:Create(
                            LibUSC:GetTypeDefault(paramType):GetName())
                    end
                else
                    self:Inflate(Param.Parameters[i], paramType)
                end

                if Param.Parameters[i].AddListener then
                    Param.Parameters[i]:AddListener(Param.SetValue, Param)
                end
                if Param.Parameters[i].AddStructureListener then
                    Param.Parameters[i]:AddStructureListener(Param.FireStructureChanged, Param)
                end
            end
		end
		
		-- remove extra parameters from saved variables; ticket #6
		local numTypes = (Param.ParameterTypes and #Param.ParameterTypes or 0) + 1
		for i = #Param.Parameters, numTypes, -1 do
			table.remove(Param.Parameters, i)
		end
        
        if Param.unavailable then
            -- Legacy conditions retain their data but cannot contribute a
            -- stale boolean or number to a modern-client expression.
            Param:Pause()
        elseif Param.Call then
            xpcall(function() Param:SetValue() end, geterrorhandler())
        end
    end
end

-- Base Function -----------------------------------------------------------------------------------
LibUSC.BaseParameter = LibUSC.BaseParameter or {}
LibUSC.BaseParameter.category = "Misc"

function LibUSC.BaseParameter:GetName()
    return self.name
end

function LibUSC.BaseParameter:GetType()
    return self.type
end

function LibUSC.BaseParameter:GetCategory()
    return self.category
end

function LibUSC.BaseParameter:GetVersion()
    return self.version or 1
end

function LibUSC.BaseParameter:GetEvents()
    return self.Events
end

function LibUSC.BaseParameter:GetParameterTypes()
    return self.ParameterTypes
end

function LibUSC.BaseParameter:GetConfigString()
    return self.ConfigString
end


function LibUSC.BaseParameter:GetDescription()
    return self.description
end

function LibUSC.BaseParameter:GetParameter(index)
    return self.Parameters[index]
end

function LibUSC.BaseParameter:SetParameter(index, Parameter, preservePrevious)
    assert(type(index) == "number", "Bad param #1 (number expected, got "..tostring(index)..")")
    assert(type(Parameter) == "table", "Bad param #2 (table expected, got "..tostring(Parameter)..")")
  
    local previousParam = self.Parameters[index]
    
    -- Remove the old parameter
    if previousParam then
        if previousParam.RemoveListener then
            previousParam:RemoveListener(self.SetValue, self)
        end
        if previousParam.RemoveStructureListener then
            previousParam:RemoveStructureListener(self.FireStructureChanged, self)
        end
        if not preservePrevious then
            LibUSC:Deflate(previousParam)
        end
    end
    
    -- Add the new parameter
    self.Parameters[index] = Parameter
    if Parameter.AddListener then
        Parameter:AddListener(self.SetValue, self)
    end
    if Parameter.AddStructureListener then
        Parameter:AddStructureListener(self.FireStructureChanged, self)
    end
    
    self:SetValue()
    self:FireStructureChanged()
    
    return previousParam
end

function LibUSC.BaseParameter:IsValid()
    return true
end

function LibUSC.BaseParameter:AddListener(arg1, arg2, ...)

    local Instance, Callback, Parameters
    
    if type(arg1) == "table" then
        assert(type(arg2) == "function", 
            "Bad param #2 (function expected, got "..tostring(arg2)..")")
        
        Instance = arg1
        Callback = arg2
        Parameters = {arg1, ...}
    else
        assert(type(arg1) == "function", 
            "Bad param #1 (table or function expected, got "..tostring(arg1)..")")
            
        Instance = 1
        Callback = arg1
        Parameters = {arg2, ...}
    end
        
    self.ValueListeners[Callback] = self.ValueListeners[Callback] or {}
    assert(nil == self.ValueListeners[Callback][Instance], "Listener already registered")
    self.ValueListeners[Callback][Instance] = Parameters
end

function LibUSC.BaseParameter:RemoveListener(arg1, arg2)

    local Instance, Callback
    
    if type(arg1) == "table" then
        assert(type(arg2) == "function", 
            "Bad param #2 (function expected, got "..tostring(arg2)..")")
        
        Instance = arg1
        Callback = arg2
        
    else
        assert(type(arg1) == "function", 
            "Bad param #1 (table or function expected, got "..tostring(arg1)..")")
            
        Instance = 1
        Callback = arg1
    end
    
    assert(self.ValueListeners[Callback][Instance], "No such listener")
    self.ValueListeners[Callback][Instance] = nil
    
    if not next(self.ValueListeners[Callback]) then
        self.ValueListeners[Callback] = nil
    end
end

local TempCallback, TempParams
local function FireValueChanged()
    TempCallback(unpack(TempParams))
end

function LibUSC.BaseParameter:FireValueChanged()
    for Callback, Instances in pairs(self.ValueListeners) do
        TempCallback = Callback
        for Instance, Params in pairs(Instances) do
            TempParams = Params
            xpcall(FireValueChanged, geterrorhandler())
        end
    end
end

function LibUSC.BaseParameter:GetValue()
    return self.value
end

-- Notify dependent expressions when the ability to evaluate changes, even if
-- the last *valid* value is identical. An unavailable value is not false.
function LibUSC.BaseParameter:Pause()
    if self.paused then return false end
    self.paused = true
    self:FireValueChanged()
    return false
end

function LibUSC.BaseParameter:SetValue(value)
    if self.unavailable or IsSecret(value) then return self:Pause() end
    if self.combatSensitive and InRestrictedCombat() then
        return self:Pause()
    end
    if self.Parameters then
        for _, child in ipairs(self.Parameters) do
            if child.paused or child.unavailable then return self:Pause() end
        end
    end
    if value == nil then
        if not self.Call or self.unavailable then return false end
        local status, result = pcall(self.Call, self)
        if not status then
            -- Unexpected errors are reported once; secret-value errors are
            -- expected restrictions, not add-on defects or user-action errors.
            if not IsSecretError(result) and not self._errorReported then
                self._errorReported = true
                if type(geterrorhandler) == "function" then
                    geterrorhandler()("Kong condition '" .. self.name .. "': " .. tostring(result))
                end
            end
            return self:Pause()
        end
        value = result
    end
    if IsSecret(value) or value == LibUSC.PAUSED then
        return self:Pause()
    end
    -- A Call might have discovered a paused descendant during evaluation.
    if self.Parameters then
        for _, child in ipairs(self.Parameters) do
            if child.paused or child.unavailable then return self:Pause() end
        end
    end
    local resumed = self.paused
    self.paused = nil
    self._errorReported = nil
    local changed = value ~= self.value
    if changed then self.value = value end
    if changed or resumed then self:FireValueChanged() end
    return true
end

function LibUSC.BaseParameter:Equals(Condition)

    if (self.type ~= Condition.type) or (self.name ~= Condition.name) 
    or (self:GetConfigString() ~= Condition:GetConfigString()) 
    or (#self.Parameters ~= #Condition.Parameters) then
        return false
    end
    
    for i=1,#self.Parameters do
        if not self.Parameters[i]:Equals(Condition.Parameters[i]) then
            return false
        end
    end
    
    return true
end

function LibUSC.BaseParameter:AddStructureListener(Callback, ...)
    assert(type(Callback) == "function", "Bad param #1 (function expected, got "..tostring(Callback)..")")
    
    local Args = {...}
    self.StructureListeners[Callback] = Args
end

function LibUSC.BaseParameter:RemoveStructureListener(Callback)
    self.StructureListeners[Callback] = nil
end

local function FireStructureChanged()
    TempCallback(unpack(TempParams))
end

function LibUSC.BaseParameter:FireStructureChanged()
    for Callback, Params in pairs(self.StructureListeners) do
        TempCallback, TempParams = Callback, Params
        xpcall(FireStructureChanged, geterrorhandler())
    end
end

function LibUSC.BaseParameter:GetConfigString()
    return self.configString or self.name
end

function LibUSC.BaseParameter:GetMenuOverrideString()
    return self.menuOverrideString
end

function LibUSC.BaseParameter:OnEvent(event)
    self:SetValue()
end

LibUSC.BaseParameter.updatePeriod = .1   
function LibUSC.BaseParameter:OnUpdate(elapsed)
    self:SetValue()
end

function LibUSC.BaseParameter:Clone()
    local clonedParams = {}
    for i, Param in ipairs(self.Parameters) do
        tinsert(clonedParams, Param:Clone())
    end
    if self.isUserEntered then
        tinsert(clonedParams, self.value)
    end
    return LibUSC:Create(self.name, unpack(clonedParams))
end

-- Condition API -----------------------------------------------------------------------------------
function LibUSC:RegisterParameter(name, Param)
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    assert(type(Param) == "table", "Bad param #2 (table expected, got "..tostring(Param)..")")
    assert(type(Param.type) == "string", "Type required, got "..tostring(Param.type)..")")
    
    Param.name = name
    setmetatable(Param, {__index=LibUSC.BaseParameter})
    if Param:GetVersion() > self:GetParameterVersion(Param.name) then
        self.Parameters[name] = Param
        self.TypeDefaults[Param.type] = self.TypeDefaults[Param.type] or Param
    end
end

function LibUSC:GetParameterVersion(name)
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    
    if self.Parameters[name] then
        return self.Parameters[name].version or 1
    end
    return 0
end

function LibUSC:SetTypeDefault(class, name)
    assert(type(class) == "string", "Bad param #1 (string expected, got "..tostring(class)..")")
    assert(type(name) == "string", "Bad param #1 (string expected, got "..tostring(name)..")")
    assert(self.Parameters[name], "Invalid Function name: "..name)
    
    self.TypeDefaults[class] = self.Parameters[name]
end

-- Internal ----------------------------------------------------------------------------------------
function LibUSC:GetTypeDefault(class) 
    assert(type(class) == "string" or type(class) == "table", 
        "Bad param #1 (string or table expected, got "..tostring(class)..")")
    
    if (type(class) == "table") then
        return self.TypeDefaults[class[1]] or error("Unknown type: "..class[1])
    else 
        return self.TypeDefaults[class] or error("Unknown type: "..class)
    end
end

function LibUSC:RegisterEvent(event, Param)
    if missingEvents[event] then
        self.UpdateListeners[Param] = self.UpdateListeners[Param] or 1
        return
    end
    if not self.EventListeners[event] then
        local ok = pcall(self.frame.RegisterEvent, self.frame, event)
        if not ok then
            missingEvents[event] = true
            self.UpdateListeners[Param] = self.UpdateListeners[Param] or 1
            return
        end
        self.EventListeners[event] = {}
    end
    self.EventListeners[event][Param] = true
end

function LibUSC:UnregisterEvent(event, Param)
    local listeners = self.EventListeners[event]
    if not listeners then return end
    listeners[Param] = nil
    if not next(listeners) then
        self.EventListeners[event] = nil
        if event ~= "PLAYER_REGEN_ENABLED" then
            self.frame:UnregisterEvent(event)
        end
    end
end

LibUSC.frame = CreateFrame("Frame");

LibUSC.frame:SetScript("OnEvent", function(_, event, ...)
    if LibUSC.EventListeners[event] then
        for Param, Args in pairs(LibUSC.EventListeners[event]) do
            if (Param.combatSensitive and InRestrictedCombat()) or ContainsSecret(...) then
                Param:Pause()
            else
                local result, errMsg = pcall(Param.OnEvent, Param, event, ...)
                if not result then
                    if IsSecretError(errMsg) then
                        Param:Pause()
                    elseif not Param._eventErrorReported then
                        Param._eventErrorReported = true
                        geterrorhandler()(errMsg)
                    end
                else
                    Param._eventErrorReported = nil
                end
            end
        end
    end
end)

LibUSC.frame:SetScript("OnUpdate", function(_, elapsed)
    for Param, timer in pairs(LibUSC.UpdateListeners) do
        timer = timer - elapsed
        if timer <= 0 then
            timer = Param.updatePeriod
            if Param.combatSensitive and InRestrictedCombat() then
                Param:Pause()
            else
                local result, errMsg = pcall(Param.OnUpdate, Param, elapsed)
                if not result then
                    if IsSecretError(errMsg) then
                        Param:Pause()
                    elseif not Param._updateErrorReported then
                        Param._updateErrorReported = true
                        geterrorhandler()(errMsg)
                    end
                else
                    Param._updateErrorReported = nil
                end
            end
        end
        LibUSC.UpdateListeners[Param] = timer
    end
end)

LibUSC.Parameters = {}
LibUSC.TypeDefaults = {}
LibUSC.EventListeners = {}
LibUSC.UpdateListeners = {}
-- Refresh the whole dependency tree after restrictions are lifted. The order
-- (children before parents) prevents stale And/Or/Not evaluations.
LibUSC.frame:RegisterEvent("PLAYER_REGEN_ENABLED")
local originalOnEvent = LibUSC.frame:GetScript("OnEvent")
LibUSC.frame:SetScript("OnEvent", function(self, event, ...)
    originalOnEvent(self, event, ...)
    if event == "PLAYER_REGEN_ENABLED" then LibUSC:RefreshAll() end
end)
