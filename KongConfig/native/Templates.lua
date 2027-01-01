-- Templates
do
    -- Detached template bundles and rule copies. Never mutate the source or
    -- destination while checking a transfer. Storage owns saved bundles.
    local _, UI = ...
    local M, T = UI.Model, UI.RuleLinks
    local api, Conditions, fadeFields = M.api, M.lib, M.fadeFields
    local Templates = {}
    UI.Templates = Templates

    local identities = {followGroup = true, _legacyFrame = true, _legacyBlocked = true, _extraFields = true, _legacyFlags = true, index = true, version = true, TriggerDefaults = true, mouseoverArea = true,
        independentPet = true, independentToT = true, linkPartyLayouts = true, linkChatParts = true, fadeChatControls = true, linkMeterParts = true, minimapHide = true, minimapButtons = true, minimapControls = true, detailsOverrideAlpha = true}

    local function FadeValues(source)
        local values = {}
        for _, key in ipairs(fadeFields) do values[key] = rawget(source, key) end
        return values
    end

    local function SetFade(target, values)
        for _, key in ipairs(fadeFields) do target[key] = values[key] end
    end

    ---@param draft KongDraft
    ---@param scopes table<string, boolean>
    ---@return table bundle # Detached template containing only the selected scopes.
    function Templates.Transfer(draft, scopes)
        local record = draft.record
        local bundle = {version = 1, scopes = M.Copy(scopes)}
        local rules = M.Rules(record)
        if scopes.conditions then
            bundle.conditions = {}
            for _, item in ipairs(rules) do
                local trigger = M.Copy(item.trigger)
                SetFade(trigger, {})
                bundle.conditions[#bundle.conditions + 1] = trigger
            end
        end
        if scopes.fade then
            bundle.fade = {defaults = FadeValues(record.TriggerDefaults), rules = {}}
            for index, item in ipairs(rules) do bundle.fade.rules[index] = FadeValues(item.trigger) end
        end
        if scopes.groups then bundle.groups = M.Copy(draft.groups or {}) end
        if scopes.mouseover then
            bundle.mouseover = {trigger = M.Copy(M.Mouseover(record)), enabled = record.mouseoverEnabled}
            if scopes.groups == nil then bundle.mouseover.groups = M.Copy(draft.groups) end
        end
        if scopes.other then
            bundle.other = {fields = {}, defaults = {}}
            for key, value in pairs(record) do
                if type(key) ~= "number" and not identities[key] and key ~= "mouseoverEnabled" then bundle.other.fields[key] = M.Copy(value) end
            end
            for key, value in pairs(record.TriggerDefaults) do
                local isFade = false
                for _, field in ipairs(fadeFields) do if field == key then isFade = true end end
                if not isFade then bundle.other.defaults[key] = M.Copy(value) end
            end
        end
        return bundle
    end

    local function ValidateTemplateFade(values, path)
        if type(values) ~= "table" then error(path .. " must be a table", 0) end
        for _, field in ipairs(fadeFields) do
            local value = rawget(values, field)
            if Conditions.IsSecretValue(value) then error(path .. "." .. field .. " is unreadable", 0) end
            if value ~= nil then
                local alpha = field == "alphaIn" or field == "alphaOut"
                local valid = type(value) == "number" and value == value and value >= 0 and value < math.huge
                if not valid or (alpha and value > 1) then
                    error(path .. "." .. field .. (alpha and " must be a number between 0 and 1"
                        or " must be a finite, nonnegative number"), 0)
                end
            end
        end
    end

    local function ValidateScopes(scopes)
        assert(type(scopes) == "table", "Missing template sections")
        local hasSection
        for key, value in pairs(scopes) do
            assert((key == "conditions" or key == "fade" or key == "mouseover" or key == "groups" or key == "other")
                and type(value) == "boolean", "Invalid template section")
            if value then hasSection = true end
        end
        assert(hasSection, "The template has no saved sections")
    end

    -- Track ancestors only. Two branches may share an otherwise valid node.
    local function ValidateNode(node, depth, seen)
        assert(type(node) == "table" and type(node.name) == "string", "Invalid template condition")
        assert(not seen[node] and depth <= 64, "Template condition is cyclic or too deeply nested")
        if node.name == "Unit in Range of Spell" and api.SpellRange then assert(api.SpellRange.ValidateOptions(node)) end
        seen[node] = true
        if node.Parameters ~= nil then
            assert(type(node.Parameters) == "table", "Invalid template parameters")
            for _, child in ipairs(node.Parameters) do ValidateNode(child, depth + 1, seen) end
        end
        seen[node] = nil
    end

    local function ValidateCombination(tree, trigger, ids)
        assert(not tree.conditionOnly, "A condition-only card cannot have a combination")
        local used = {}
        local groups = 0
        local function Link(node, depth)
            assert(type(node) == "table" and depth <= 62, "Invalid template combination")
            local op = node.op
            if node.group ~= nil then
                assert(node.group == true and (op == "And" or op == "Or"), "Invalid subgroup")
                groups = groups + 1
            end
            if op == "Own" then
                assert(not used.Own, "Duplicate own condition")
                used.Own = true
            elseif op == "Rule" then
                local ref = node.id
                assert(ids[ref] and ids[ref] ~= trigger and not used[ref], "Invalid linked card")
                used[ref] = true
            else
                assert(op == "Not" or op == "And" or op == "Or", "Invalid condition operator")
                Link(node[1], depth + 1)
                if op ~= "Not" then Link(node[2], depth + 1) end
            end
        end
        Link(tree.expression, 0)
        assert(used.Own, "Missing own condition")
        if groups > 0 then
            local _, operands = T.Flat(tree.expression)
            assert(groups == 1 and operands, "Only one subgroup level is supported")
            assert(T.OperandCount(tree.expression) <= T.limit, "Too many conditions in the combination")
        end
    end

    local function ValidateTree(trigger, ids, seen)
        local tree = trigger.KongConfigTree
        if tree == nil then return end
        assert(type(tree) == "table" and (tree.conditionOnly == nil or tree.conditionOnly == true),
            "Invalid template rule tree")
        assert(tree.limited == nil or tree.limited == true, "Invalid template combination limit")
        assert(tree.negated == nil or tree.negated == true, "Invalid rule negation")
        assert(tree.action == nil or tree.action == "show" or tree.action == "hide", "Invalid stored rule action")
        ValidateNode(tree.base, 0, seen)
        if tree.expression then ValidateCombination(tree, trigger, ids) end
    end

    local function RuleIndex(index)
        return type(index) == "number" and index >= 1 and index < math.huge and index == math.floor(index)
    end

    local function ValidateList(rules)
        assert(type(rules) == "table", "Invalid template conditions")
        local count, last = 0, 0
        for index in pairs(rules) do
            assert(RuleIndex(index), "Invalid template rule index")
            count, last = count + 1, math.max(last, index)
        end
        assert(count == last, "Template conditions must be a contiguous list")
    end

    -- All IDs must be known before checking forward links. Preserve the order
    -- of structural errors, including those in cards that were not selected.
    local function ValidateRules(rules, seen)
        ValidateList(rules)
        local ids = {}
        for index, trigger in ipairs(rules) do
            assert(type(trigger) == "table", "Invalid template rule")
            ValidateTemplateFade(trigger, "conditions[" .. index .. "]")
            ValidateNode(trigger.Condition, 0, seen)
            assert(not M.IsMouseover(trigger), "Mouseover rules belong in the mouseover section")
            local action = trigger.visibilityAction
            assert(action == nil or action == "show" or action == "hide", "Invalid template rule action")
            local id = trigger.KongConfigRuleID
            if id ~= nil then
                assert(RuleIndex(id) and not ids[id], "Invalid template rule reference")
                ids[id] = trigger
            end
        end
        for _, trigger in ipairs(rules) do ValidateTree(trigger, ids, seen) end
    end

    local function ValidateFades(fade)
        assert(type(fade) == "table" and type(fade.defaults) == "table"
            and type(fade.rules) == "table", "Invalid template fades")
        ValidateTemplateFade(fade.defaults, "fade.defaults")
        for index, values in pairs(fade.rules) do
            -- Only numeric rule positions are consumed. Older bundles may be sparse.
            if RuleIndex(index) then
                ValidateTemplateFade(values, "fade.rules[" .. index .. "]")
            end
        end
    end

    local function ValidateGroups(mouse)
        assert(type(mouse) == "table", "Invalid template mouseover")
        assert(mouse.enabled == nil or type(mouse.enabled) == "boolean", "Invalid mouseover state")
        if mouse.groups == nil then return end
        local groups, problem, index = api.ValidateGroupNames(mouse.groups)
        if not groups then
            local field = index and "mouseover.groups[" .. index .. "]" or "mouseover.groups"
            error(field .. " - " .. problem, 0)
        end
        return groups
    end

    local function ValidateMouseTrigger(trigger, seen)
        assert(trigger == nil or type(trigger) == "table", "Invalid mouseover rule")
        if trigger then
            ValidateTemplateFade(trigger, "mouseover.trigger")
            ValidateNode(trigger.Condition, 0, seen)
            assert(M.IsMouseover(trigger), "Invalid template mouseover rule")
        end
    end

    local function ValidateOther(other)
        assert(type(other) == "table" and type(other.fields) == "table"
            and type(other.defaults) == "table", "Invalid template settings")
        for key in pairs(other.fields) do
            assert(type(key) == "string" and not identities[key], "Template cannot replace frame identity")
        end
        assert(other.fields.mouseoverEnabled == nil, "Mouseover state belongs in the mouseover section")
        for _, field in ipairs({"managementEnabled", "justHide"}) do
            local value = other.fields[field]
            assert(value == nil or type(value) == "boolean", "Invalid template setting: " .. field)
        end
    end

    -- Check every supplied section before checking for missing ones. Both the
    -- preview and the final paste must reject a bundle altered in the meantime.
    function Templates.ValidateBundle(bundle)
        if type(bundle) ~= "table" or bundle.version ~= 1 then return false, "Unsupported template version" end
        local groupNames
        local ok, reason = pcall(function()
            ValidateScopes(bundle.scopes)
            local seen = {}
            if bundle.conditions ~= nil then ValidateRules(bundle.conditions, seen) end
            if bundle.fade ~= nil then ValidateFades(bundle.fade) end
            if bundle.mouseover ~= nil then
                groupNames = ValidateGroups(bundle.mouseover)
                ValidateMouseTrigger(bundle.mouseover.trigger, seen)
            end
            if bundle.groups ~= nil then
                assert(type(bundle.groups) == "table", "Invalid group memberships")
                groupNames = ValidateGroups({groups = bundle.groups})
            end
            if bundle.other ~= nil then ValidateOther(bundle.other) end
            for section, enabled in pairs(bundle.scopes) do
                assert(not enabled or bundle[section] ~= nil, "Missing template section: " .. section)
            end
        end)
        return ok, not ok and tostring(reason) or nil, groupNames
    end

    -- A whole-list replacement keeps the previous fades by position. The
    -- mouseover trigger is outside rule numbering and retains its own slot.
    local function ReplaceRules(record, rules)
        local oldRules = M.Rules(record)
        local mouse, mouseIndex = M.Mouseover(record)
        for index = #record, 1, -1 do record[index] = nil end
        for index, trigger in ipairs(rules) do
            record[index] = M.Copy(trigger)
            if oldRules[index] then
                local old = oldRules[index].trigger
                SetFade(record[index], FadeValues(old))
                if M.Equal(M.RuleCondition(old), M.RuleCondition(trigger)) then T.SameCard(record[index], old) end
            end
        end
        if mouse then table.insert(record, math.min(mouseIndex, #record + 1), mouse) end
    end

    local function ReplaceMouseover(result, mouse)
        local record = result.record
        for index = #record, 1, -1 do if M.IsMouseover(record[index]) then table.remove(record, index) end end
        if mouse.trigger then record[#record + 1] = M.Copy(mouse.trigger) end
        record.mouseoverEnabled = mouse.enabled

    end

    local function ReplaceOther(record, other)
        for key in pairs(record) do
            if type(key) ~= "number" and not identities[key] and key ~= "mouseoverEnabled" then record[key] = nil end
        end
        for key, value in pairs(other.fields) do record[key] = M.Copy(value) end
        local kept = FadeValues(record.TriggerDefaults)
        record.TriggerDefaults = M.Copy(other.defaults)
        SetFade(record.TriggerDefaults, kept)
    end

    --- Validate a replacement draft before returning it. No core writes.
    ---@param draft KongDraft
    ---@param bundle table
    ---@param scopes table<string, boolean>
    ---@param ruleSelection? integer[]
    ---@return KongDraft|nil result
    ---@return string|nil reason
    ---@return KongRuleCopyResult|nil copiedRules
    function Templates.Paste(draft, bundle, scopes, ruleSelection)
        local G = UI.MouseoverGroups
        if draft.record.followGroup and G.Active(draft) and (scopes.conditions or scopes.fade or scopes.mouseover) then
            return nil, "Edit the group or stop following it first."
        end
        local valid, reason, groups = Templates.ValidateBundle(bundle)
        if not valid then return nil, reason end
        local result = M.Copy(draft)
        local record = result.record
        for index, trigger in ipairs(draft.record) do T.SameCard(record[index], trigger) end
        local copiedRules
        if ruleSelection and scopes.conditions then
            copiedRules, reason = T.CopyRules(record, bundle.conditions, ruleSelection, (scopes.fade or scopes.ruleFades) and bundle.fade.rules)
            if not copiedRules then return nil, reason end
        elseif scopes.conditions and bundle.conditions then
            ReplaceRules(record, bundle.conditions)
        end
        if scopes.fade and bundle.fade then
            SetFade(record.TriggerDefaults, bundle.fade.defaults)
            if not ruleSelection then
                for index, item in ipairs(M.Rules(record)) do SetFade(item.trigger, bundle.fade.rules[index] or {}) end
            end
        end
        if scopes.mouseover and bundle.mouseover then ReplaceMouseover(result, bundle.mouseover) end
        if scopes.groups or (scopes.groups == nil and scopes.mouseover and bundle.scopes.groups == nil) then
            result.groups = groups or {}
        end
        if UI.groupView and draft == UI.draft then
            result.groups = {}
        elseif scopes.other and bundle.other then ReplaceOther(record, bundle.other) end
        T.Remember(record, T.Remember(draft.record))
        local ok
        ok, reason = T.Validate(record, T.Snapshot(draft.record))
        if not ok then return nil, reason end
        return result, nil, copiedRules
    end

    -- Append independent rules with their linked operands. The frame defaults,
    -- membership and existing rules stay untouched even when a rule is rejected.
    function Templates.AppendSaved(draft, bundle)
        local valid, reason = Templates.ValidateBundle(bundle)
        if not valid then return nil, reason end
        local indices = {}
        for i, trigger in ipairs(bundle.conditions or {}) do
            if not T.ConditionOnly(trigger) then indices[#indices + 1] = i end
        end
        local result, problem, stats = Templates.Paste(draft, bundle, {conditions = true, ruleFades = bundle.scopes.fade}, indices)
        if not result then return nil, problem end
        if stats.added == 0 then return nil, stats.rejected[1] and stats.rejected[1].reason or "No new rules to add." end
        return result, nil, stats
    end

    local lowHealthWarning = "Player Health below 35%"
    local warningDefinition = M.lib.Parameters[lowHealthWarning]
    -- Both the rule menu and Quick Conditions use these recipes. Build new
    -- nodes for each request so that two edits never share a mutable tree.
    local N = M.Node
    local builtins = {
        {section = "General", id = "player_in_combat", name = "In Combat", help = "Show while you are in combat.",
            create = function() return N("Unit in Combat") end},
        {id = "target_or_soft_enemy", name = "Target Exists (or Soft Enemy)",
            help = "Show while you have a target or Action Targeting has selected an enemy.", linked = true,
            create = function() return N("Or", N("Unit Exists", N("Target")), N("Unit Exists", N("Soft Enemy"))) end},
        {id = "instance", name = "In Instance", help = "Show while inside a dungeon or raid.", linked = true,
            create = function() return N("Or", N("Unit in Instance", N("Dungeon")), N("Unit in Instance", N("Raid"))) end},
        {id = "flying_or_mounted", name = "Flying or Mounted",
            help = "Hide during taxi flights or while mounted. Mouseover can still reveal the frame.", linked = true, action = "hide",
            create = function() return N("Or", N("Player Is On Taxi"), N("Unit is Mounted")) end},
        {section = "Health", id = "recent_health_update", name = "Player Health Changing",
            help = "Each health update shows this frame for 3 seconds. Another update restarts the timer.\n\nThe frame can fade before you're fully healed or stay visible briefly after you reach full health.", event = "Unit Health Update"},
        {id = "low_health", name = "Player Health Below 80%", help = "Show below 80% health.", health = true,
            create = function(options) return N("Unit Health is Low", N("Player"), M.Number(options.threshold or 80)) end},
        {id = "low_health_warning", name = "Player Health at 35% or Less", help = warningDefinition and warningDefinition.description,
            create = function() return N(lowHealthWarning) end},
        {section = "Power", id = "recent_power_update", name = "Player Power Changing",
            help = "Each matching power update shows this frame for 3 seconds. Another update restarts the timer.\n\nChoose which resource to track. The timer can end before the bar fills up.", event = "Unit Power Update"},
        {id = "low_primary_power", name = "Player Mana/Energy Below 50%",
            help = "Show below 50% Mana or Energy. Inactive for other primary resources.", mana = true,
            create = function(options)
                return N("Unit Power is Low", N("Auto (Mana/Energy)"), N("Player"), M.Number(options.threshold or 50))
            end},
    }

    -- The exposed rule types are fixed for the loaded client. Keep only the
    -- names so checking a template does not build and sort the picker repeatedly.
    local availableRules
    local function Available(current)
        local definition = M.lib.Parameters[current.name]
        if not definition or definition.unavailable or definition.unavailableOnClient then return false end
        if definition.type == "Truth" and current.name ~= "And" and current.name ~= "Or" and current.name ~= "Not"
            and current.name ~= "Unit Health is Low" and not availableRules[current.name] then return false end
        for _, child in ipairs(current.Parameters or {}) do if not Available(child) then return false end end
        return true
    end

    -- Build a template only when its full expression is available. Mainline health
    -- and power templates also need the capabilities used to display secret values.
    local function Builtin(item, options)
        local node
        if item.event and Conditions.Parameters[item.event] then
            node = N("Event Occurred Recently", M.Default(item.event), M.Number(3))
        elseif item.create then
            node = item.create(options or {})
        else
            return nil, "Unknown built-in template"
        end
        -- A public menu filter must not decide whether a native health curve
        -- exists. Validate the recipe operands and its own capability below.
        if not availableRules then
            availableRules = {}
            for _, choice in ipairs(UI.Catalog.RuleItems()) do
                if not choice.unavailable then availableRules[choice.name] = true end
            end
        end
        if not Available(node) then return nil, "Unavailable on this client" end
        if (item.health or item.mana) and M.lib.Client.isMainline then
            local c = M.lib.Client.capabilities
            if item.health and not c.healthCurve or item.mana and not c.powerCurve then
                return nil, "Secret curve APIs unavailable on this client"
            end
        end
        return {Condition = M.Root(node), visibilityAction = item.action or "show"}
    end

    -- Compare template conditions for duplicates. Only binary And and Or allow
    -- swapped children. Preserve grouping and compare options on both sides.
    local function SameCondition(a, b)
        if not a or not b or a.name ~= b.name then return false end
        local left, right = a.Parameters or {}, b.Parameters or {}
        if #left ~= #right then return false end
        for key, value in pairs(a) do
            if key ~= "Parameters" and not M.Equal(value, b[key]) then return false end
        end
        for key in pairs(b) do
            if key ~= "Parameters" and a[key] == nil then return false end
        end
        if #left == 2 and (a.name == "And" or a.name == "Or") then
            return (SameCondition(left[1], right[1]) and SameCondition(left[2], right[2]))
                or (SameCondition(left[1], right[2]) and SameCondition(left[2], right[1]))
        end
        for index, child in ipairs(left) do
            if not SameCondition(child, right[index]) then return false end
        end
        return true
    end

    function Templates.AppendBuiltin(draft, item, options, inspect)
        local trigger, reason = Builtin(item, options)
        if not trigger then return false, reason end
        if options and options.action then trigger.visibilityAction = options.action end
        for _, existing in ipairs(draft.record) do
            if existing.visibilityAction == trigger.visibilityAction and not T.ConditionOnly(existing)
                and SameCondition(trigger.Condition, existing.Condition) then
                return false, "This frame already has the complete template rule."
            end
        end
        if not item.linked then return T.Append(draft.record, {trigger}, inspect) end
        local expression = trigger.Condition.Parameters[1]
        trigger.Condition = M.Root(expression.Parameters[1])
        local source = {Condition = M.Root(expression.Parameters[2]), visibilityAction = "show"}
        return T.Template(draft.record, trigger, {source}, expression.name, inspect)
    end

    function Templates.Builtins()
        return builtins
    end
end

-- Storage
do
    -- Store saved templates, clipboard data and sidebar preferences.
    local _, UI = ...
    local M = UI.Model
    local S = {}
    UI.Storage = S
    local all = {conditions = true, fade = true, mouseover = true, groups = true, other = true}
    S.all = all

    function S.Initialize()
        if KongConfig_DB == nil then KongConfig_DB = {version = 1, templates = {}} end
        if type(KongConfig_DB) ~= "table" then return {version = 0, templates = {}} end
        -- Preserve malformed and future-version data rather than silently replacing it.
        if KongConfig_DB.version == 1 and KongConfig_DB.templates == nil then KongConfig_DB.templates = {} end
        return KongConfig_DB
    end

    function S.Templates()
        local db = S.Initialize()
        if db.version == 1 and type(db.templates) == "table" then return db.templates end
        return {}
    end

    -- Read all source layouts before clearing any target. A queued copy may
    -- refer to the layout of a profile that was subsequently deleted.
    local function ApplySidebarChanges(changes)
        local profiles = KongConfig_DB.sidebarProfiles
        if profiles == nil then return true end
        if type(profiles) ~= "table" then return false end
        local copies = {}
        for target, source in pairs(changes) do
            if type(target) == "string" and type(source) == "string" and type(profiles[source]) == "table" then
                copies[target] = M.Copy(profiles[source])
            end
        end
        for target, source in pairs(changes) do
            if type(target) == "string" and (source == false or type(source) == "string") then
                profiles[target] = copies[target]
            end
        end
        return true
    end

    ---@param write? boolean
    ---@return table|nil state # Absent or incompatible storage yields no state.
    function S.SidebarState(write)
        local db = S.Initialize()
        if db.version ~= 1 then return end
        M.api.ApplySidebarChanges(ApplySidebarChanges)
        if db.sidebarProfiles == nil and write then db.sidebarProfiles = {} end
        if type(db.sidebarProfiles) ~= "table" then return end
        local key = M.api.ProfileKey()
        if db.sidebarProfiles[key] == nil and write then db.sidebarProfiles[key] = {overrides = {}, collapsed = {}} end
        local state = db.sidebarProfiles[key]
        if type(state) == "table" and type(state.overrides) == "table" and type(state.collapsed) == "table" then return state end
    end

    function S.Copy(draft, scopes)
        S.clipboard = UI.Templates.Transfer(draft, scopes)
    end

    ---@param name string
    ---@param draft KongDraft
    ---@param scopes table<string, boolean>
    ---@return boolean ok
    ---@return string|nil reason
    function S.Save(name, draft, scopes)
        name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
        if name == "" or #name > 80 then return false, "Use a preset name with 1-80 characters" end
        local db = S.Initialize()
        if db.version ~= 1 or type(db.templates) ~= "table" then
            return false, "Preset storage is unavailable or belongs to a newer Kong version"
        end
        db.templates[name] = UI.Templates.Transfer(draft, scopes)
        return true
    end

    -- A confirmation can outlive the menu and a replacement under the same name.
    function S.Delete(name, expected)
        local templates = S.Templates()
        if templates[name] == nil or expected ~= nil and templates[name] ~= expected then return false end
        templates[name] = nil
        return true
    end
end
