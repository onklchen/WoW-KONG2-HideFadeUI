-- Suggest matching values for editor inputs.
local _, UI = ...
local W = UI.Controls

function W.Autocomplete(parent, options)
    local edit = W.Edit(parent)
    local hint = W.Label(edit, options.hint or "", "placeholder")
    hint:SetPoint("LEFT", 8, 0)
    hint:SetPoint("RIGHT", -8, 0)
    local icon
    if options.icon then
        icon = edit:CreateTexture(nil, "ARTWORK")
        icon:SetSize(17, 17)
        icon:SetPoint("LEFT", 6, 0)
        icon:Hide()
    end
    local value, matches, selected = "", {}, nil
    local ignore = false

    function edit:CloseSuggestions()
        matches, selected = {}, nil
        if W.menu and W.menu.keepAnchor == self then W.menu:Hide() end
    end

    function edit:SetCompletion(text, texture)
        self:CloseSuggestions()
        value = text or ""
        ignore = true
        self:SetText(value)
        ignore = false
        hint:SetShown(value == "")
        if icon then
            icon:SetTexture(texture)
            icon:SetShown(texture ~= nil)
            self:SetTextInsets(texture and 28 or 8, 8, 0, 0)
        end
    end

    local function Choose(item)
        if not item then return end
        edit:CloseSuggestions()
        if edit:HasFocus() then edit:ClearFocus() end
        options.accept(edit, item)
    end

    local function ShowMatches()
        local items = {}
        for index, item in ipairs(matches) do
            items[index] = {label = item.label, icon = item.icon, help = item.help,
                selected = selected == index, action = function() Choose(item) end}
        end
        if #items > 0 then
            W.Menu(edit, items, nil, nil, {fitAnchor = true, minWidth = options.menuMinimum, maxHeight = 256})
        else
            edit:CloseSuggestions()
        end
    end

    local function Query(typing)
        local text = edit:GetText():match("^%s*(.-)%s*$")
        local _, characters = text:gsub("[^\128-\191]", "")
        local empty = options.openEmpty and text == ""
        if not edit:HasFocus() or not edit:IsVisible()
            or (not empty and ((not typing and text == value) or characters < (options.minimum or 1))) then
            edit:CloseSuggestions()
            return
        end
        matches, selected = options.match(edit, text) or {}, nil
        ShowMatches()
    end

    edit:HookScript("OnTextChanged", function()
        if ignore then return end
        local text = edit:GetText()
        hint:SetShown(text == "")
        if icon and text ~= value then icon:Hide(); edit:SetTextInsets(8, 8, 0, 0) end
        Query(true)
    end)
    edit:HookScript("OnEditFocusGained", function() Query(false) end)
    edit:HookScript("OnEditFocusLost", function()
        if W.menu and W.menu.keepAnchor == edit and W.menu:IsMouseOver() then return end
        edit:CloseSuggestions()
        if options.restore then options.restore(edit) end
    end)
    edit:HookScript("OnHide", function() edit:CloseSuggestions() end)
    edit:SetScript("OnArrowPressed", function(_, key)
        if not W.menu or W.menu.keepAnchor ~= edit or #matches == 0 then return end
        if key == "DOWN" or key == "UP" then
            selected = math.max(1, math.min(#matches, (selected or (key == "DOWN" and 0 or #matches + 1))
                + (key == "DOWN" and 1 or -1)))
            ShowMatches()
            local row = W.menu.rows[selected]
            local scroll = W.menu.scroll
            local offset = (selected - 1) * 32
            local current = scroll:GetVerticalScroll()
            if row and offset < current then scroll:SetVerticalScroll(offset)
            elseif row and offset + row:GetHeight() > current + scroll:GetHeight() then
                scroll:SetVerticalScroll(math.min(scroll:GetVerticalScrollRange(), offset + row:GetHeight() - scroll:GetHeight()))
            end
            UI.Layout.ClampScroll(scroll)
        end
    end)
    edit:SetScript("OnEnterPressed", function()
        local query = edit:GetText():match("^%s*(.-)%s*$")
        local item = W.menu and W.menu.keepAnchor == edit and selected and matches[selected]
        if not item and options.exact then item = options.exact(edit, query) end
        if not item and options.first and W.menu and W.menu.keepAnchor == edit then item = matches[1] end
        if item then Choose(item)
        elseif query ~= value and options.invalid then options.invalid(edit) end
    end)
    edit:SetScript("OnEscapePressed", function()
        edit:CloseSuggestions()
        if edit:HasFocus() then edit:ClearFocus() end
    end)
    return edit
end
