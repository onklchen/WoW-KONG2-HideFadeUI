-- Kong-specific AceGUI hierarchical menu widget.
-- Uses Blizzard_Menu on Retail/Forever, UIDropDownMenu on clients without it.
local Type, Version = "EasyMenuDropDown", 3
local AceGUI = LibStub and LibStub("AceGUI-3.0", true)
if not AceGUI or (AceGUI:GetWidgetVersion(Type) or 0) >= Version then return end

local function SortItems(items, comp)
    table.sort(items, comp)
    for _, item in ipairs(items) do
        if item.menuList then SortItems(item.menuList, comp) end
    end
end

local function Choose(self, item, path)
    self.open = false
    self.value = item.value
    self.ValuePath = path
    self:SetText(item.text)
    self:Fire("OnValueChanged", item.value)
end

local function BuildModernMenu(self, parent, items, path)
    for _, item in ipairs(items) do
        local entryPath = {}
        for i, value in ipairs(path) do entryPath[i] = value end
        table.insert(entryPath, item.value)
        if item.menuList then
            local desc = parent:CreateButton(item.text)
            BuildModernMenu(self, desc, item.menuList, entryPath)
        else
            parent:CreateButton(item.text, function()
                Choose(self, item, entryPath)
            end)
        end
    end
end

local function BuildLegacyMenu(dropdown, level, list)
    for _, item in ipairs(list) do
        local info = UIDropDownMenu_CreateInfo()
        info.text = item.text
        info.value = item.value
        info.notCheckable = true
        if item.menuList then
            info.hasArrow = true
            info.menuList = item.menuList
            info.notClickable = true
        else
            info.func = function()
                local path = {item.value}
                Choose(dropdown.obj, item, path)
                if CloseDropDownMenus then CloseDropDownMenus() end
            end
        end
        UIDropDownMenu_AddButton(info, level)
    end
end

local methods = {
    OnAcquire = function(self)
        self:SetWidth(210)
        self:SetHeight(26)
        self:SetMenuList({})
        self:SetText("")
        self.value = nil
    end,
    OnWidthSet = function(self, width)
        self.button:SetWidth(math.max(20, width - 18))
    end,
    SetMenuList = function(self, menuList)
        self.menuList = menuList or {}
    end,
    SetText = function(self, text)
        self.text:SetText(text and tostring(text) or "")
    end,
    SetLabel = function(self, text)
        self.label:SetText(text)
    end,
    SetMultiselect = function(self, value)
        self.multiselect = value
    end,
    AddItem = function(self, value, arg2, arg3)
        local text = type(arg2) == "string" and arg2 or tostring(value)
        local submenu = type(arg2) == "table" and arg2 or arg3
        local item = { value = value, text = text }
        if submenu then
            submenu.menuList = submenu.menuList or {}
            table.insert(submenu.menuList, item)
        else
            table.insert(self.menuList, item)
        end
        return item
    end,
    GetValue = function(self) return self.value end,
    SetValue = function(self, value)
        self.value = value
        self:SetText(value)
        for _, item in ipairs(self.menuList) do
            if item.value == value then self:SetText(item.text) break end
        end
    end,
    GetValuePath = function(self) return self.ValuePath end,
    SetValuePath = function(self, ...) self.ValuePath = {...} end,
    Sort = function(self, comp)
        SortItems(self.menuList, comp or function(a, b) return a.text < b.text end)
    end,
    IsOpen = function(self)
        if self.activeMenu and self.activeMenu.IsShown then
            return self.activeMenu:IsShown()
        end
        if _G.DropDownList1 and not (MenuUtil and MenuUtil.CreateContextMenu) then
            return _G.DropDownList1:IsShown()
        end
        return false
    end,
    Close = function(self)
        self.open = false
        if CloseDropDownMenus and not (MenuUtil and MenuUtil.CreateContextMenu) then
            CloseDropDownMenus()
        end
    end,
    OpenAt = function(self, owner)
        owner = owner or self.button
        if MenuUtil and MenuUtil.CreateContextMenu then
            self.open = true
            self.activeMenu = MenuUtil.CreateContextMenu(owner, function(_, rootDescription)
                BuildModernMenu(self, rootDescription, self.menuList, {})
            end)
        elseif UIDropDownMenu_Initialize and ToggleDropDownMenu then
            self.open = true
            UIDropDownMenu_Initialize(self.dropdown, function(_, level, menuList)
                BuildLegacyMenu(self.dropdown, level, menuList or self.menuList)
            end, nil, nil, self.menuList)
            ToggleDropDownMenu(1, nil, self.dropdown, "cursor", 0, 0, self.menuList)
        end
    end,
}

local function Constructor()
    local frame = CreateFrame("Frame", nil, UIParent)
    local label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, -3)
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetPoint("TOPLEFT", 0, 0)
    button:SetHeight(24)
    local text = button:GetFontString()
    local dropdown = CreateFrame("Frame", Type .. AceGUI:GetNextWidgetNum(Type), frame,
        (MenuUtil and MenuUtil.CreateContextMenu) and nil or "UIDropDownMenuTemplate")
    local widget = {frame=frame, label=label, button=button, dropdown=dropdown,
                    text=text, menuList={}, ValuePath={}, type=Type}
    for name, method in pairs(methods) do widget[name] = method end
    button:SetScript("OnClick", function() widget:OpenAt(button) end)
    dropdown.obj = widget
    return AceGUI:RegisterAsWidget(widget)
end
AceGUI:RegisterWidgetType(Type, Constructor, Version)
