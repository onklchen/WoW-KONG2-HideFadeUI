-- Region Access
do
    -- Guard reads of UI regions and their properties.
    local _, addon = ...
    local IsSecret = addon.Conditions.IsSecretValue
    local access = {}
    addon.RegionAccess = access

    local function Forbidden(object, allowTable)
        local method = object.IsForbidden
        if type(method) == "function" then return method(object) end
        if allowTable and type(object) == "table" and type(object.IsObjectType) ~= "function" then
            return false
        end
    end

    function access.CanRead(object, allowTable)
        if IsSecret(object) then return false end
        local kind = type(object)
        if kind ~= "table" and kind ~= "userdata" then return false end
        local ok, forbidden = pcall(Forbidden, object, allowTable)
        return ok and not IsSecret(forbidden) and forbidden == false
    end

    function access.IsReserved(object)
        return not IsSecret(object) and object ~= nil
            and (rawequal(object, UIParent) or rawequal(object, WorldFrame) or rawequal(object, GameTooltip))
    end
end

-- Frame Path
do
    -- Parse and resolve saved frame paths through guarded lookups.
    local _, addon = ...
    local Path = {}
    addon.FramePath = Path

    local IsSecret = addon.Conditions.IsSecretValue
    local Access = addon.RegionAccess
    local parentStep, unreadable = ":GetParent()", "Frame reference is unreadable"
    local parent = {}
    local escapes = {a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v",
        ["\\"] = "\\", ['"'] = '"', ["'"] = "'"}
    Path.Unreadable = unreadable

    local function SkipSpace(text, position)
        return position + #text:sub(position):match("^%s*")
    end

    local function EscapeControl(char)
        return string.format("\\%03d", char:byte())
    end

    function Path.KeySuffix(key)
        if type(key) == "string" then
            return '["' .. key:gsub("\\", "\\\\"):gsub('"', '\\"')
                :gsub("[%z\1-\31\127]", EscapeControl) .. '"]'
        elseif type(key) == "number" then
            if key == 0 then return "[0]" end
            return "[" .. string.format("%.17g", key) .. "]"
        end
        return "[" .. tostring(key) .. "]"
    end

    -- Parse one path component without evaluating Lua. Return the typed key and
    -- bytes consumed. False is a valid bracket key, so nil signals failure.
    local function ReadKey(rest)
        local dot, field = rest:match("^(%.%s*)([%a_][%w_]*)")
        if field then return field, #dot + #field end
        if rest:sub(1, 1) ~= "[" then return end
        local start = SkipSpace(rest, 2)
        local quote = rest:sub(start, start)
        if quote == '"' or quote == "'" then
            local close = rest:find(quote, start + 1, true)
            if not close then return end
            local escape = rest:find("\\", start + 1, true)
            if not escape or escape > close then
                local finish = SkipSpace(rest, close + 1)
                if rest:sub(finish, finish) == "]" then return rest:sub(start + 1, close - 1), finish end
                return
            end
            local letters, cursor = {}, start + 1
            while cursor <= #rest do
                local char = rest:sub(cursor, cursor)
                if char == quote then
                    local finish = SkipSpace(rest, cursor + 1)
                    if rest:sub(finish, finish) == "]" then return table.concat(letters), finish end
                    return
                end
                if char == "\\" then
                    cursor = cursor + 1
                    local digits = rest:sub(cursor):match("^(%d%d?%d?)")
                    if digits then
                        local byte = tonumber(digits)
                        if byte > 255 then return end
                        char, cursor = string.char(byte), cursor + #digits - 1
                    else
                        char = escapes[rest:sub(cursor, cursor)]
                        if not char then return end
                    end
                end
                letters[#letters + 1] = char
                cursor = cursor + 1
            end
            return
        end
        local token, finish = rest:sub(start):match("^([%w%+%-%.]+)%s*%]()")
        if token == "true" then return true, start + finish - 2 end
        if token == "false" then return false, start + finish - 2 end
        local key = token and token:match("^[%+%-%.%dEe]+$") and tonumber(token)
        if key and math.abs(key) < math.huge then return key, start + finish - 2 end
    end

    local function Parse(input)
        if IsSecret(input) or type(input) ~= "string" or #input > 2048 then return nil, "Invalid frame path" end
        local path = input:match("^%s*(.-)%s*$")
        if path == "_G" or path:match("^_G%s*[%[%.:]") then path = path:sub(SkipSpace(path, 3)) end
        if path == "" then return nil, "Enter a frame name or path" end
        local first = path:match("^([%a_][%w_]*)")
        local steps, parts, position = {}, {}, 1
        if first then
            steps[1], parts[1], position = first, Path.KeySuffix(first), #first + 1
        end
        while position <= #path do
            position = SkipSpace(path, position)
            local rest = path:sub(position)
            local parentCall = #steps > 0 and rest:match("^:%s*GetParent%s*%(%s*%)")
            local childCall, digits = rest:match("^(:ChildByID%((%d+)%))")
            if childCall and #steps > 0 then
                local id = tonumber(digits)
                if not id or id < 1 or id > 2147483647 then return nil, "Invalid child ID" end
                steps[#steps + 1], parts[#parts + 1] = {childID = id}, ":ChildByID(" .. id .. ")"
                position = position + #childCall
            elseif parentCall then
                steps[#steps + 1], parts[#parts + 1] = parent, parentStep
                position = position + #parentCall
            else
                local key, consumed = ReadKey(rest)
                if not consumed then return nil, "Use a named frame, fields, indexes, or :GetParent()" end
                steps[#steps + 1], parts[#parts + 1] = key, Path.KeySuffix(key)
                position = position + consumed
            end
        end
        return steps, table.concat(parts)
    end

    local function Read(object, key)
        if key == parent then
            if not Path.IsRegion(object) then return nil, "GetParent() requires a UI region" end
            return object:GetParent()
        end
        -- A declarative selector, never a method call from user input. Do not
        -- persist sibling ordinals: pools may allocate children in another order.
        if type(key) == "table" then
            if not Path.IsRegion(object) then return nil, unreadable end
            local count = object:GetNumChildren()
            if IsSecret(count) or count > 256 then return nil, unreadable end
            local children, found = {object:GetChildren()}, nil
            for i = 1, count do
                local child = children[i]
                if not Access.CanRead(child) then return nil, unreadable end
                local id = child:GetID()
                if IsSecret(id) then return nil, unreadable end
                if id == key.childID then
                    if found then return nil, "Ambiguous child ID" end
                    found = child
                end
            end
            return found
        end
        return object[key]
    end

    local function IsObject(value)
        local kind = type(value)
        return kind == "table" or kind == "userdata"
    end

    local function CanTraverse(object, readable)
        if not readable then return Access.CanRead(object, true) end
        if readable[object] then return true end
        if not Access.CanRead(object, true) then return false end
        readable[object] = true
        return true
    end

    local function Resolve(steps, readable)
        local object = _G
        for _, key in ipairs(steps) do
            if not IsObject(object) then return nil, "Frame path crosses a value that is not an object" end
            if object ~= _G and not CanTraverse(object, readable) then return nil, unreadable end
            local ok, value, problem = pcall(Read, object, key)
            if not ok or IsSecret(value) then return nil, unreadable end
            if problem then return nil, problem end
            if value == nil then return nil end
            object = value
        end
        if IsObject(object) and not Access.CanRead(object, true) then return nil, unreadable end
        return object
    end

    function Path.Key(input)
        local steps, canonical = Parse(input)
        if steps then return canonical end
    end

    function Path.Resolve(input)
        local steps, canonical = Parse(input)
        if not steps then return nil, nil, canonical end
        local object, problem = Resolve(steps)
        if problem then return nil, nil, problem end
        return object, canonical, object == nil and "Frame is not loaded" or nil
    end

    function Path.SavedResolver(input)
        if IsSecret(input) then return nil, unreadable end
        local steps, problem = Parse(input)
        if steps then
            -- A single key can be monitored by identity without walking a path.
            local key
            if #steps == 1 then key = steps[1] end
            return function(readable) return Resolve(steps, readable) end, nil, key
        end
        return nil, problem
    end

    local function CheckObject(region)
        if type(region.IsObjectType) ~= "function" then return false end
        local isRegion = region:IsObjectType("Region")
        if IsSecret(isRegion) or isRegion ~= true then return false end
        return type(region.GetAlpha) == "function" and type(region.SetAlpha) == "function"
    end

    function Path.IsRegion(region)
        if not Access.CanRead(region) then return false end
        local ok, usable = pcall(CheckObject, region)
        return ok and usable == true
    end

    function Path.IsManageable(region)
        return Path.IsRegion(region) and not Access.IsReserved(region)
    end
end
