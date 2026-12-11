if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
-- Initialized by the module's existing login pass; no feature bootstrap frame.
local _, ns = ...
local EUI = EllesmereUI
local WSkin = ns.WSkin
if not (EUI and WSkin) then return end

local pickers, loader
local PAGE_SIZE = 80

local function Enabled()
    return EllesmereUIDB and EllesmereUIDB.charSheetIconSearch == true
        and not EUI.BlizzWindowSkinsKilled()
end

local function AttachPicker(popup)
    local strip
    local queueKey = popup:GetName() .. "IconSearch"
    local selector = popup.IconSelector
    local preview = popup.BorderBox.SelectedIconArea.SelectedIconButton

    local function SelectIcon(icon)
        if not (Enabled() and icon) or InCombatLockdown() then return end
        if not popup:IsVisible() or popup:IsForbidden() or popup:IsProtected()
            or preview:IsForbidden() or preview:IsProtected()
            or selector:IsForbidden() or selector:IsProtected() then return end
        -- Native selection methods only: never replace the provider, callbacks or save handler.
        selector:SetSelectedIndex(popup:GetIndexOfIcon(icon))
        preview:SetIconTexture(icon)
        popup:SetSelectedIconText()
        strip.input:ClearFocus()
        for _, result in ipairs(strip.buttons) do
            result.selected:SetShown(result.entry ~= nil and result.entry.icon == icon)
        end
    end

    local function RenderResults()
        local grid = strip.results
        local pages = math.max(1, math.ceil(#strip.matches / PAGE_SIZE))
        strip.page = math.max(1, math.min(strip.page, pages))
        local dx, dy = (grid:GetWidth() - 12) / 10, (grid:GetHeight() - 28) / 8
        local size = math.max(1, math.min(dx, dy) - 4)
        local selected = preview:GetIconTexture()
        for i = 1, PAGE_SIZE do
            local entry = strip.matches[(strip.page - 1) * PAGE_SIZE + i]
            local button = strip.buttons[i]
            if entry and not button then
                button = CreateFrame("Button", nil, grid)
                WSkin.Button(button)
                button.icon = button:CreateTexture(nil, "ARTWORK")
                button.icon:SetPoint("TOPLEFT", 2, -2)
                button.icon:SetPoint("BOTTOMRIGHT", -2, 2)
                button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
                button.selected = button:CreateTexture(nil, "OVERLAY")
                button.selected:SetAllPoints()
                button.selected:SetColorTexture(1, 0.8, 0.2, 0.3)
                button:SetScript("OnClick", function(self) SelectIcon(self.entry and self.entry.icon) end)
                button:SetScript("OnEnter", function(self)
                    if self.entry then EUI.ShowWidgetTooltip(self, self.entry.name) end
                end)
                button:SetScript("OnLeave", function() EUI.HideWidgetTooltip() end)
                strip.buttons[i] = button
            end
            if button then
                button.entry = entry
                button:SetShown(entry ~= nil)
                button:SetEnabled(not InCombatLockdown())
                if entry then
                    EUI.PanelPP.Size(button, size, size)
                    button:ClearAllPoints()
                    EUI.PanelPP.Point(button, "TOPLEFT", grid, "TOPLEFT",
                        6 + ((i - 1) % 10) * dx, -4 - math.floor((i - 1) / 10) * dy)
                    button.icon:SetTexture(entry.icon)
                    button.selected:SetShown(entry.icon == selected)
                end
            end
        end
        grid.status:SetText(EllesmereUI.Lf("%d icons - Page %d/%d", #strip.matches, strip.page, pages))
        grid.empty:SetShown(#strip.matches == 0)
        grid.previous:SetEnabled(strip.page > 1)
        grid.next:SetEnabled(strip.page < pages)
    end

    local function ReadNativeIcons()
        if strip.nativeIcons then return strip.nativeIcons end
        strip.nativeIcons, strip.allowedIcons = {}, {}
        for i = 1, popup:GetNumIcons() do
            local icon = popup:GetIconByIndex(i)
            if icon then
                local key = C_UIFileAsset.GetFileID(icon) or icon
                if not strip.allowedIcons[key] then
                    strip.allowedIcons[key] = true
                    strip.nativeIcons[#strip.nativeIcons + 1] = icon
                end
            end
        end
        return strip.nativeIcons
    end

    local function AddMatch(icon, name, entry)
        local key = C_UIFileAsset.GetFileID(icon) or icon
        -- Restricted filters use native membership, not filename guesses or lookup origin.
        if strip.filter ~= IconSelectorPopupFrameIconFilterTypes.All then
            ReadNativeIcons()
            if not strip.allowedIcons[key] then return end
        end
        if strip.seen[key] then return end
        strip.seen[key] = true
        strip.matches[#strip.matches + 1] = entry or { icon = icon, name = name }
    end

    local function NormalizeSearch(text)
        return (strlower(text):gsub("%s+", ""))
    end

    local function BuildCatalog()
        if strip.catalog then return end
        strip.catalog = {}
        strip.specNames, strip.spells = {}, {}
        strip.lastQuery, strip.candidates = nil, nil
        -- Read the current native list once per opening/filter, only for a name search.
        for _, icon in ipairs(ReadNativeIcons()) do
            local name = type(icon) == "number" and C_Texture.GetFilenameFromFileDataID(icon) or icon
            if type(name) == "string" and name ~= "" then
                name = name:match("([^\\/]+)$") or name
                strip.catalog[#strip.catalog + 1] = { icon = icon, name = name, search = NormalizeSearch(name) }
            end
        end
        -- Partial spell names are limited to the spellbook; exact names use C_Spell below.
        for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
            if info and info.name then
                local specName = ((info.specID and info.specID > 0)
                    or (info.offSpecID and info.offSpecID > 0)) and NormalizeSearch(info.name) or nil
                if specName then strip.specNames[specName] = true end
                for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                    local spell = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
                    if spell and spell.spellID and spell.iconID and spell.name and spell.name ~= "" then
                        local entry = {
                            icon = spell.iconID, name = spell.name, search = NormalizeSearch(spell.name),
                            spell = true, specName = specName, sharedClass = line == Enum.SpellBookSkillLineIndex.Class,
                        }
                        strip.catalog[#strip.catalog + 1] = entry
                        strip.spells[#strip.spells + 1] = entry
                    end
                end
            end
        end
    end

    local function UpdateResults()
        if not (strip and strip:IsVisible()) then return end
        local query = strip.input:GetText():match("^%s*(.-)%s*$")
        strip.placeholder:SetShown(query == "")
        strip.clear:SetShown(query ~= "")
        if not Enabled() or query == "" or not popup.iconDataProvider then strip.results:Hide(); return end
        if InCombatLockdown() then
            strip.results:Hide()
            ns.CombatQueue.Defer(queueKey .. "Results", UpdateResults)
            return
        end
        strip.filter = popup:GetIconFilter()
        wipe(strip.matches)
        wipe(strip.seen)
        strip.page = 1
        local mode, value = query:match("^(%a+)%s*:%s*(.-)$")
        if mode then mode = mode:lower(); query = value end
        if not mode or mode == "icon" or mode == "spell" or mode == "item" then
            local id = query:match("^%d+$") and tonumber(query)
            if id then
                if id > 0 and id <= 2147483647 then
                    if (not mode or mode == "icon") and C_UIFileAsset.IsKnownFile(id) then
                        AddMatch(id, EllesmereUI.Lf("Icon ID: %d", id))
                    end
                    if not mode or mode == "spell" then
                        local info = C_Spell.GetSpellInfo(id)
                        if info and info.iconID then AddMatch(info.iconID, info.name) end
                    end
                    if not mode or mode == "item" then
                        local icon = C_Item.GetItemIconByID(id)
                        if icon then
                            local label = EllesmereUI.Lf("Item ID: %d\nIcon ID: %d", id, icon)
                            AddMatch(icon, label)
                            -- Keep both IDs visible when the item shares an existing result's icon.
                            for _, entry in ipairs(strip.matches) do
                                if entry.icon == icon then
                                    if entry.name ~= label then entry.name = entry.name .. "\n" .. label end
                                    break
                                end
                            end
                        end
                    end
                end
            elseif mode ~= "item" and query ~= "" then
                if mode ~= "icon" then
                    local info = C_Spell.GetSpellInfo(query)
                    if info and info.iconID then AddMatch(info.iconID, info.name) end
                end
                BuildCatalog()
                query = NormalizeSearch(query)
                -- Separate from prefix narrowing: a completed spec name can add new matches.
                if mode ~= "icon" and strip.specNames[query] then
                    for _, entry in ipairs(strip.spells) do
                        if entry.specName == query or entry.sharedClass then
                            AddMatch(entry.icon, entry.name, entry)
                        end
                    end
                end
                local source = strip.catalog
                if strip.lastQuery and query:sub(1, #strip.lastQuery) == strip.lastQuery then
                    source = strip.candidates
                end
                local candidates = {}
                for _, entry in ipairs(source) do
                    if entry.search:find(query, 1, true) then
                        candidates[#candidates + 1] = entry
                        if (mode ~= "icon" or not entry.spell) and (mode ~= "spell" or entry.spell) then
                            AddMatch(entry.icon, entry.name, entry)
                        end
                    end
                end
                strip.lastQuery, strip.candidates = query, candidates
            end
        end
        strip.results:Show()
        RenderResults()
    end

    local function Build()
        local PP = EUI.PanelPP
        local font = EUI.GetFontPath("blizzardSkin") or STANDARD_TEXT_FONT
        strip = CreateFrame("Frame", nil, popup)
        strip:Hide()
        strip:SetFrameLevel(popup.BorderBox:GetFrameLevel() + 10)
        strip:SetHeight(20)
        PP.Point(strip, "BOTTOMLEFT", popup, "BOTTOMLEFT", 24, 14)
        PP.Point(strip, "BOTTOMRIGHT", popup.BorderBox.OkayButton, "BOTTOMLEFT", -8, 0)
        strip.matches, strip.seen, strip.buttons = {}, {}, {}

        -- Keep filtering state off Blizzard's provider and recycled rows.
        local grid = CreateFrame("Frame", nil, popup.IconSelector)
        grid:Hide()
        grid:SetAllPoints(popup.IconSelector)
        grid:SetFrameLevel(popup.IconSelector:GetFrameLevel() + 20)
        grid:EnableMouse(true)
        grid:EnableMouseWheel(true)
        local bg = grid:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.025, 0.025, 0.025, 1)
        grid:SetScript("OnMouseWheel", function(_, delta)
            strip.page = strip.page + (delta > 0 and -1 or 1)
            RenderResults()
        end)
        grid.status = grid:CreateFontString(nil, "OVERLAY")
        grid.status:SetFont(font, 10, "")
        grid.status:SetPoint("BOTTOM", 0, 5)
        grid.empty = grid:CreateFontString(nil, "OVERLAY")
        grid.empty:SetFont(font, 12, "")
        grid.empty:SetPoint("CENTER")
        grid.empty:SetText(EllesmereUI.L("No matching icons."))
        for _, direction in ipairs({ "previous", "next" }) do
            local button = CreateFrame("Button", nil, grid)
            PP.Size(button, 22, 18)
            PP.Point(button, direction == "previous" and "BOTTOMLEFT" or "BOTTOMRIGHT",
                grid, direction == "previous" and "BOTTOMLEFT" or "BOTTOMRIGHT",
                direction == "previous" and 6 or -6, 2)
            local label = button:CreateFontString(nil, "OVERLAY")
            label:SetFont(font, 12, "")
            label:SetPoint("CENTER")
            button:SetFontString(label)
            button:SetText(direction == "previous" and "<" or ">")
            WSkin.Button(button)
            WSkin.StateButtonLabel(button)
            button:SetScript("OnClick", function()
                strip.page = strip.page + (direction == "previous" and -1 or 1)
                RenderResults()
            end)
            grid[direction] = button
        end
        strip.results = grid

        local input = CreateFrame("EditBox", nil, strip)
        input:SetAllPoints()
        input:SetAutoFocus(false)
        input:SetMaxLetters(100)
        input:SetFont(font, 11, "")
        input:SetTextInsets(5, 23, 0, 0)
        WSkin.EditBox(input)
        local placeholder = input:CreateFontString(nil, "OVERLAY")
        placeholder:SetFont(font, 10, "")
        placeholder:SetTextColor(0.5, 0.5, 0.5, 1)
        placeholder:SetPoint("LEFT", 5, 0)
        placeholder:SetPoint("RIGHT", -23, 0)
        placeholder:SetJustifyH("LEFT")
        placeholder:SetText(EllesmereUI.L("Spell name, icon name or ID"))
        strip.input, strip.placeholder = input, placeholder
        local clear = CreateFrame("Button", nil, input)
        PP.Size(clear, 18, 18)
        PP.Point(clear, "RIGHT", input, "RIGHT", -1, 0)
        local label = clear:CreateFontString(nil, "OVERLAY")
        label:SetFont(font, 11, "")
        label:SetPoint("CENTER")
        clear:SetFontString(label)
        clear:SetText("x")
        clear:SetScript("OnClick", function() input:SetText("") end)
        strip.clear = clear
        input:SetScript("OnTextChanged", UpdateResults)
        input:SetScript("OnEnterPressed", function()
            if not strip.results:IsVisible() then return end
            local first = strip.matches[(strip.page - 1) * PAGE_SIZE + 1]
            if first then SelectIcon(first.icon) end
        end)
        input:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
        input:SetScript("OnEnter", function(self)
            EUI.ShowWidgetTooltip(self, EllesmereUI.L("Search icon filenames or spellbook spell names. A full specialization name from your spellbook also includes its spells and shared class spells. Full spell names also work. Numbers search icon, spell and item IDs; use icon:ID, spell:ID or item:ID to choose one. Click a result, then save normally. Clear the search to restore all icons."))
        end)
        input:SetScript("OnLeave", function() EUI.HideWidgetTooltip() end)
        strip:SetScript("OnShow", function(self)
            if not Enabled() then self:Hide(); return end
            self:RegisterEvent("PLAYER_REGEN_DISABLED")
            self:RegisterEvent("SPELLS_CHANGED")
            UpdateResults()
        end)
        strip:SetScript("OnHide", function(self)
            self:UnregisterAllEvents()
            self.input:ClearFocus()
            self.results:Hide()
            self.catalog, self.nativeIcons, self.allowedIcons = nil, nil, nil
            self.specNames, self.spells = nil, nil
            self.lastQuery, self.candidates = nil, nil
            wipe(self.matches)
            wipe(self.seen)
            EUI.HideWidgetTooltip()
        end)
        strip:SetScript("OnEvent", function(self, event)
            if not Enabled() then self:Hide(); return end
            if event == "SPELLS_CHANGED" then
                self.catalog = nil
            else
                self.input:ClearFocus()
            end
            UpdateResults()
        end)
    end

    local function ShowSearch()
        if not Enabled() then return end
        if not popup:IsVisible() or popup:IsForbidden() or popup:IsProtected() then return end
        if InCombatLockdown() then
            ns.CombatQueue.Defer(queueKey, ShowSearch)
            return
        end
        if not strip then Build() end
        strip.catalog, strip.nativeIcons, strip.allowedIcons = nil, nil, nil
        strip.input:SetText("")
        strip:Show()
    end

    -- The dropdown calls Internal directly, bypassing SetIconFilter.
    popup:HookScript("OnShow", ShowSearch)
    hooksecurefunc(popup, "SetIconFilterInternal", function()
        if Enabled() and strip and strip:IsVisible() then
            strip.catalog, strip.nativeIcons, strip.allowedIcons = nil, nil, nil
            UpdateResults()
        end
    end)
    return function()
        if not Enabled() then
            if strip then strip:Hide() end
            return
        end
        if not strip or not strip:IsShown() then ShowSearch() end
    end
end

local function CanAttach(popup)
    local box = popup and popup.BorderBox
    local selected = box and box.SelectedIconArea
    return selected and selected.SelectedIconButton and box.OkayButton and popup.IconSelector
        and popup.SetIconFilterInternal and not popup:IsForbidden() and not popup:IsProtected()
end

function ns.RefreshIconSearch()
    if not Enabled() then
        if loader then loader:UnregisterAllEvents() end
        if pickers then
            for _, refresh in pairs(pickers) do refresh() end
        end
        return
    end
    if InCombatLockdown() then
        ns.CombatQueue.Defer("IconSearchInit", ns.RefreshIconSearch)
        return
    end
    if not pickers then pickers = setmetatable({}, { __mode = "k" }) end
    for _, name in ipairs({ "GearManagerPopupFrame", "MacroPopupFrame" }) do
        local popup = _G[name]
        if CanAttach(popup) then
            if not pickers[popup] then pickers[popup] = AttachPicker(popup) end
            pickers[popup]()
        end
    end
    -- Macro UI is load-on-demand; never load it just to install a search field.
    if not _G.MacroPopupFrame then
        if not loader then
            loader = CreateFrame("Frame")
            loader:SetScript("OnEvent", function(self, _, name)
                if name ~= "Blizzard_MacroUI" then return end
                self:UnregisterAllEvents()
                ns.RefreshIconSearch()
            end)
        end
        loader:RegisterEvent("ADDON_LOADED")
    elseif loader then
        loader:UnregisterAllEvents()
    end
end
