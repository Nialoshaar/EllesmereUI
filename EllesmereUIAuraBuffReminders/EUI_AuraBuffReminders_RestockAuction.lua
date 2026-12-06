if EUI_CLIENT_BLOCKED then return end

local addonName, ns = ...
local I = ns._abrInternals
if not I or I.broken or not I.EABR.FOREVER then return end

local dock, launcher, host, loader, enabled, windowSkin
local settings, restock
local CloseRestock, CloseDialog, RefreshLauncher, RefreshFamilySections, OnFamilyEvent
local PrepareSelected, UpdateRestockActions, SyncPurchaseButton
local securePurchaseButton, hookedBuyouts = nil, {}
local familyState
local presetKeys, presetItems, hasPresetResults, sortOrder, reverseSort
local sortButtons = {}

local function SelectConsumablesCategory()
    local categories = host.CategoriesList
    if not categories or not categories.SetSelectedCategory or categories:IsProtected()
        or host:IsProtected() or InCombatLockdown() or not AuctionCategories then
        return
    end

    for index, category in ipairs(AuctionCategories) do
        if category.name == AUCTION_CATEGORY_CONSUMABLES then
            -- The native category callback enables the Required Level column.
            if categories:GetSelectedCategory() ~= index then
                categories:SetSelectedCategory(index)
            end
            return
        end
    end
end

local function CanSearch()
    if not host.BrowseResultsFrame or not host.BrowseResultsFrame:IsVisible() then
        if not restock then
            dock.status:SetText(EllesmereUI.L("Open the Auction House Buy list to search."))
        end
        return false
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        if not restock then
            dock.status:SetText(EllesmereUI.L("Auction House is busy. Try again."))
        end
        return false
    end
    return true
end

local function ClearPreset()
    if restock then CloseRestock() end
    if not presetKeys then return end
    presetKeys, presetItems, hasPresetResults, sortOrder, reverseSort = nil, nil, nil, nil, nil
    for _, button in ipairs(sortButtons) do
        button:Hide()
        button:ClearAllPoints()
    end
end

local function GetSortValue(row)
    if sortOrder == Enum.AuctionHouseSortOrder.Price then
        return row.minPrice
    elseif sortOrder == Enum.AuctionHouseSortOrder.Name then
        local info = C_AuctionHouse.GetItemKeyInfo(row.itemKey)
        return info and info.itemName
    elseif sortOrder == Enum.AuctionHouseSortOrder.Level then
        return C_AuctionHouse.GetExtraBrowseInfo(row.itemKey)
    end
end

local function SortAvailableRows(rows, indices)
    local sortByName = sortOrder == Enum.AuctionHouseSortOrder.Name
    local valueType = sortByName and "string" or "number"
    local values = {}
    for _, index in ipairs(indices) do
        local value = GetSortValue(rows[index])
        if not issecretvalue(value) and type(value) == valueType then values[index] = value end
    end

    table.sort(indices, function(a, b)
        local left, right = values[a], values[b]
        if left == nil then return right == nil and a < b end
        if right == nil then return true end
        if sortByName then
            local comparison = strcmputf8i(left, right)
            if comparison == 0 then return a < b end
            return reverseSort and comparison > 0 or not reverseSort and comparison < 0
        end
        if left == right then return a < b end
        return reverseSort and left > right or not reverseSort and left < right
    end)
end

local function ApplyPresetResults()
    if not presetKeys or not hasPresetResults or InCombatLockdown() then return end

    local browse = host.BrowseResultsFrame
    local list = browse.ItemList
    local scrollBox = list.ScrollBox
    local rows = browse.browseResults
    if not browse:IsVisible() or not rows or #rows == 0
        or host:IsProtected() or browse:IsProtected() or list:IsProtected()
        or not scrollBox or scrollBox:IsProtected() then return end

    local indices = {}
    for index, row in ipairs(rows) do
        if not presetItems[row.itemKey.itemID] then return end
        local quantity = row.totalQuantity
        if not issecretvalue(quantity) and type(quantity) == "number" and quantity > 0 then
            indices[#indices + 1] = index
        end
    end

    local complete = C_AuctionHouse.HasFullBrowseResults()
    local shouldSort = sortOrder and complete and #indices > 1
    if #indices == #rows and not shouldSort then return end
    if #indices == 0 and complete then
        list:SetCustomError(BROWSE_NO_RESULTS)
        return
    end
    if shouldSort then SortAvailableRows(rows, indices) end

    -- The native table builder resolves each element back to its original auction row.
    scrollBox:SetDataProvider(CreateDataProvider(indices), ScrollBoxConstants.RetainScrollPosition)
end

local function SortPreset(button)
    if not presetKeys then return end
    local order = button.order
    reverseSort = order == sortOrder and not reverseSort
    sortOrder = order
    if C_AuctionHouse.HasFullBrowseResults() then ApplyPresetResults() end
end

local function RefreshSortButtons()
    if not presetKeys then return end
    local browse = host.BrowseResultsFrame
    local builder = browse.ItemList and browse.ItemList.tableBuilder
    if not builder or not builder.EnumerateHeaders or not browse:IsVisible() then return end

    -- Native headers repeat Blizzard's previous browse query. Overlay only the
    -- sortable headers while the exact-item search owns the result list.
    local count = 0
    for header in builder:EnumerateHeaders() do
        if header.sortOrder and header:IsShown() and header:IsEnabled() then
            count = count + 1
            local button = sortButtons[count]
            if not button then
                button = CreateFrame("Button", nil, browse)
                button:SetMouseClickEnabled(true)
                button:SetMouseMotionEnabled(false)
                button:SetScript("OnClick", SortPreset)
                sortButtons[count] = button
            end
            button.order = header.sortOrder
            button:SetFrameStrata(header:GetFrameStrata())
            button:SetFrameLevel(header:GetFrameLevel() + 1)
            button:ClearAllPoints()
            button:SetAllPoints(header)
            button:Show()
        end
    end
    for i = count + 1, #sortButtons do
        sortButtons[i]:Hide()
        sortButtons[i]:ClearAllPoints()
    end
end

local function SendSearch(keys, items)
    presetKeys, presetItems = keys, items
    hasPresetResults, sortOrder, reverseSort = false, nil, nil
    dock.status:SetText("")
    C_AuctionHouse.SearchForItemKeys(presetKeys, {
        { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
    })
    RefreshSortButtons()
end

local function SearchFamily(button)
    if not enabled or not CanSearch() then return end
    if not button.itemKeys then
        local keys, items = {}, {}
        for _, source in ipairs(button.sources) do
            for _, item in ipairs(source) do
                local id = type(item) == "table" and item[1] or item
                if not items[id] then
                    keys[#keys + 1] = C_AuctionHouse.MakeItemKey(id)
                    items[id] = true
                end
            end
        end
        button.itemKeys, button.itemIDs = keys, items
    end
    if #button.itemKeys == 0 then return end
    SelectConsumablesCategory()
    SendSearch(button.itemKeys, button.itemIDs)
end

local COMMODITY_RESULTS = "COMMODITY_SEARCH_RESULTS_UPDATED"
local COMMODITY_RECEIVED = "COMMODITY_SEARCH_RESULTS_RECEIVED"
local ITEM_RESULTS = "ITEM_SEARCH_RESULTS_UPDATED"
local QUOTE_READY = "AUCTION_HOUSE_THROTTLED_SYSTEM_READY"
local QUOTE_DROPPED = "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED"
local QUOTE_ERROR = "AUCTION_HOUSE_SHOW_ERROR"
local ITEM_DATA = "ITEM_DATA_LOAD_RESULT"
local BAG_UPDATE = "BAG_UPDATE_DELAYED"
local PLAYER_LEVEL = "PLAYER_LEVEL_UP"
local COMMODITY_PURCHASED = "COMMODITY_PURCHASED"
local COMMODITY_SUCCEEDED = "COMMODITY_PURCHASE_SUCCEEDED"
local ITEM_PURCHASED = "AUCTION_HOUSE_PURCHASE_COMPLETED"
local PRICE_UPDATED = "COMMODITY_PRICE_UPDATED"
local PRICE_UNAVAILABLE = "COMMODITY_PRICE_UNAVAILABLE"
local PURCHASE_FAILED = "COMMODITY_PURCHASE_FAILED"
local ACTION_BLOCKED = "ADDON_ACTION_BLOCKED"
local ACTION_FORBIDDEN = "ADDON_ACTION_FORBIDDEN"
local DOCK_WIDTH = 322
local CONTENT_WIDTH = DOCK_WIDTH - 28
local BUTTON_WIDTH = DOCK_WIDTH - 20
local REVIEW_SKIP_WIDTH, REVIEW_CANCEL_WIDTH = 66, 62
local REVIEW_BUTTON_GAP = 6
local REVIEW_BUTTON_WIDTH = BUTTON_WIDTH - REVIEW_SKIP_WIDTH - REVIEW_CANCEL_WIDTH - 2 * REVIEW_BUTTON_GAP
local ROW_HEIGHT = 40
local BROWSE_TOP, BROWSE_BOTTOM = 37, 70
local REVIEW_TOP, REVIEW_BOTTOM = 37, 70

local function SizePurchaseWindow(contentHeight, chromeHeight)
    local maximum = host:GetHeight() * host:GetEffectiveScale() / dock:GetEffectiveScale()
    if maximum > 0 then
        dock:SetHeight(math.min(maximum, math.max(185, contentHeight + chromeHeight)))
    end
end

local function ResizeVisibleDialog()
    if not dock or not dock:IsShown() then return end
    if restock then
        SizePurchaseWindow(dock.restockContent:GetHeight(), REVIEW_TOP + REVIEW_BOTTOM)
        dock.restockScrollTo(dock.restockScroll:GetVerticalScroll())
    else
        SizePurchaseWindow(dock.familyContent:GetHeight(), BROWSE_TOP + BROWSE_BOTTOM)
        dock.familyScrollTo(dock.families:GetVerticalScroll())
    end
end

local function SetDockFont(text, size)
    if windowSkin then
        windowSkin.FontFamily(text, nil, nil, nil, size)
    else
        text:SetFont(EllesmereUI.EXPRESSWAY, size, "")
    end
end

local function SetActionEnabled(button, enabled)
    enabled = not not enabled
    if button.restockEnabled == enabled then return end
    button.restockEnabled = enabled
    button:SetEnabled(enabled)
    button:SetAlpha((enabled or windowSkin) and 1 or 0.45)
    if button == dock.reviewSearchButton and windowSkin then
        local fill = windowSkin.GetFFD(button).bg
        if enabled then
            local r, g, b = EllesmereUI.GetAccentColor()
            fill:SetColorTexture(0.08 + 0.12 * r, 0.08 + 0.12 * g, 0.08 + 0.12 * b, 0.96)
            windowSkin.ButtonBorderColor(button, r, g, b, 0.35)
            button._label:SetTextColor(r, g, b, 1)
        else
            local theme = windowSkin.Theme
            fill:SetColorTexture(theme.bgR, theme.bgG, theme.bgB, theme.bgA)
            windowSkin.ButtonBorderColor(button)
        end
    end
end

local function IsReviewPricing(state)
    return state.selected == 0 or state.pending or state.retry or state.entries[state.quoteIndex] ~= nil
        or state.preparingCommodity or state.preparingItem
end

local function RefreshRestockTotal()
    dock.restockTotal:SetText(IsReviewPricing(restock) and "" or C_CurrencyInfo.GetCoinTextureString(restock.total))
end

UpdateRestockActions = function()
    local entry = restock.entries[restock.selected]
    SyncPurchaseButton()
    RefreshRestockTotal()
    SetActionEnabled(dock.nextButton, entry and not restock.preparingListing
        and not IsReviewPricing(restock) and not restock.submitting)
end

local function UpdateRestockTotal(costChange)
    restock.total = restock.total + costChange
    RefreshRestockTotal()
end

local function SetRowQuote(entry)
    entry.row.name:SetText(entry.lastBottle and entry.name
        or EllesmereUI.Lf("%1$s x%2$d", entry.name, entry.quantity or entry.need))
    local text
    if entry.total then
        text = C_CurrencyInfo.GetCoinTextureString(entry.total)
        if entry.lastBottle and not entry.auctionID then text = "~" .. text end
    elseif entry.failed then
        text = ERR_AUCTION_DATABASE_ERROR
    elseif entry.unpriced then
        text = EllesmereUI.L("No quote for this quantity.")
    elseif entry.quoted then
        text = AUCTION_HOUSE_NONE_AVAILABLE
    else
        text = EllesmereUI.L("Searching...")
    end
    entry.row.quote:SetText(text)
end

local function SelectNextEntry()
    local state = restock
    local previous = state.entries[state.selected]
    if previous then
        previous.row.accent:Hide()
        previous.row.highlight:Hide()
        previous.row:SetAlpha(0.45)
        if previous.total then UpdateRestockTotal(-previous.total) end
    end
    state.selected = state.selected + 1
    local entry = state.entries[state.selected]
    state.preparingListing = entry ~= nil
    if entry then
        entry.row.accent:Show()
        entry.row.highlight:Show()
        local top = (state.selected - 1) * ROW_HEIGHT
        local scroll = dock.restockScroll
        local offset = scroll:GetVerticalScroll()
        if top < offset then
            dock.restockScrollTo(top)
        elseif top + ROW_HEIGHT > offset + scroll:GetHeight() then
            dock.restockScrollTo(top + ROW_HEIGHT - scroll:GetHeight())
        end
    end
    UpdateRestockActions()
end

local function StopQuoteEvents()
    dock:UnregisterEvent(COMMODITY_RESULTS)
    dock:UnregisterEvent(COMMODITY_RECEIVED)
    dock:UnregisterEvent(ITEM_RESULTS)
    dock:UnregisterEvent(QUOTE_DROPPED)
    dock:UnregisterEvent(QUOTE_ERROR)
end

local function CanConcealFrame(frame)
    return frame and not frame:IsForbidden() and not frame:IsProtected()
        and (not frame.HasAccessConstraints or not frame:HasAccessConstraints())
end

local function ConcealFrame(frame, lower)
    local presentation = { frame = frame, alpha = frame:GetAlpha(), strata = lower and frame:GetFrameStrata() }
    frame:SetAlpha(0)
    if lower then frame:SetFrameStrata("BACKGROUND") end
    return presentation
end

local function RestoreFrame(presentation)
    if not presentation then return end
    local frame = presentation.frame
    if not CanConcealFrame(frame) then return end
    if presentation.strata then frame:SetFrameStrata(presentation.strata) end
    frame:SetAlpha(presentation.alpha)
end

local function RestoreCommodityPresentation(state, leaveNativeView)
    local presentation = state.commodityPresentation
    if not presentation or presentation.restoring then return end
    if InCombatLockdown() then
        EllesmereUI.CombatQueue.Defer("RestockCommodityPresentation", function() RestoreCommodityPresentation(state, leaveNativeView) end)
        return
    end
    presentation.restoring = true
    local buyDialog = presentation.dialog and presentation.dialog.frame
    if CanConcealFrame(buyDialog) and buyDialog:IsShown() then buyDialog:Hide() end
    local view = presentation.view.frame
    if not leaveNativeView and CanConcealFrame(view) and view:IsShown() then view:Hide() end
    RestoreFrame(presentation.overlay)
    RestoreFrame(presentation.dialog)
    RestoreFrame(presentation.view)
    state.commodityPresentation = nil
end

local function RestoreItemBuyout(state, close)
    local presentation = state.itemBuyoutPresentation
    if not presentation then return end
    if InCombatLockdown() then
        EllesmereUI.CombatQueue.Defer("RestockItemBuyoutDialog", function() RestoreItemBuyout(state, close) end)
        return
    end
    state.itemBuyoutPresentation = nil
    local dialog = presentation.frame
    if close and CanConcealFrame(dialog) and dialog:IsShown()
        and dialog.which == "BUYOUT_AUCTION" and dialog.data == presentation.data then
        dialog:Hide()
    end
    RestoreFrame(presentation)
end

local function PresentCommodityInBrowse(state, view, entry)
    if state.useNativeCommodityPage or view:IsShown() or not view.SetItemIDAndPrice or not CanConcealFrame(view)
        or not CanConcealFrame(host.BuyDialog) or host.BuyDialog:IsShown()
        or not CanConcealFrame(host.DialogOverlay) then return false end

    local presentation = { view = ConcealFrame(view, true) }
    state.commodityPresentation = presentation
    view:SetItemIDAndPrice(entry.itemID, entry.minPrice or entry.total)
    view:Show()
    return true
end

local function StopListingWatch()
    if not restock.listing then return end
    restock.listing, restock.submitting, restock.confirmationPrice = nil, nil, nil
    restock.requestingCommodityQuote, restock.commodityPurchase = nil, nil
    restock.requestingItemBuyout = nil
    RestoreCommodityPresentation(restock)
    RestoreItemBuyout(restock, true)
    if restock.preparingCommodity then
        restock.preparingCommodity, restock.commodityUpdated = nil, nil
        StopQuoteEvents()
        dock:UnregisterEvent(QUOTE_READY)
    end
    if restock.preparingItem then
        restock.preparingItem = nil
        StopQuoteEvents()
    end
    dock:UnregisterEvent(COMMODITY_PURCHASED)
    dock:UnregisterEvent(COMMODITY_SUCCEEDED)
    dock:UnregisterEvent(ITEM_PURCHASED)
    dock:UnregisterEvent(PRICE_UPDATED)
    dock:UnregisterEvent(PRICE_UNAVAILABLE)
    dock:UnregisterEvent(PURCHASE_FAILED)
    dock:UnregisterEvent(QUOTE_ERROR)
    dock:UnregisterEvent(ACTION_BLOCKED)
    dock:UnregisterEvent(ACTION_FORBIDDEN)
    dock:UnregisterEvent("PLAYER_MONEY")
    SyncPurchaseButton()
end

local function ReturnToBrowse()
    if not host:IsVisible() or InCombatLockdown() or host:IsProtected()
        or not host.SetDisplayMode or not AuctionHouseFrameDisplayMode then return end
    local commodities, items = host.CommoditiesBuyFrame, host.ItemBuyFrame
    if (commodities and commodities:IsVisible()) or (items and items:IsVisible()) then
        host:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
    end
end

local function StopFamilyUpdates()
    if not familyState then return end
    familyState = nil
    dock:UnregisterEvent(ITEM_DATA)
    dock:UnregisterEvent(PLAYER_LEVEL)
    dock:UnregisterEvent(BAG_UPDATE)
end

CloseRestock = function()
    if not restock then return end
    local wasShowingListing = restock.listing ~= nil
    StopListingWatch()
    restock = nil
    StopQuoteEvents()
    dock:UnregisterEvent(QUOTE_READY)
    dock:UnregisterEvent(ITEM_DATA)
    dock.restockPane:Hide()
    dock.families:Show()
    dock.restockButton:Show()
    dock.status:ClearAllPoints()
    dock.status:SetPoint("BOTTOMLEFT", 10, 43)
    dock.status:SetPoint("BOTTOMRIGHT", -10, 43)
    dock.status:SetText("")
    if wasShowingListing then ReturnToBrowse() end
    if enabled and dock:IsShown() and host:IsVisible() then RefreshFamilySections() end
end

local function PumpQuotes()
    local state = restock
    if not state or state.paused or state.pumping or state.pending or state.listing or not host.BrowseResultsFrame:IsVisible() then return end
    state.pumping = true
    while restock == state and not state.pending and not state.paused do
        local entry = state.retry or state.entries[state.quoteIndex]
        if not entry then break end
        if not C_AuctionHouse.IsThrottledMessageSystemReady() then
            dock:RegisterEvent(QUOTE_READY)
            break
        end
        dock:UnregisterEvent(QUOTE_READY)
        if state.retry then
            state.retry = nil
        else
            state.quoteIndex = (entry.lastBottle or state.quoteIndex) + 1
        end
        local itemID = entry.candidates and entry.candidates[entry.candidateIndex or 1] or entry.preferredID
        local itemKey = C_AuctionHouse.MakeItemKey(itemID)
        state.pending = { entry = entry, itemID = itemID, itemKey = itemKey, need = entry.need }
        state.commodityUpdated = nil
        dock:RegisterEvent(COMMODITY_RESULTS)
        dock:RegisterEvent(COMMODITY_RECEIVED)
        dock:RegisterEvent(ITEM_RESULTS)
        dock:RegisterEvent(QUOTE_DROPPED)
        dock:RegisterEvent(QUOTE_ERROR)
        local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
        local sorts = info and not info.isCommodity and state.itemSorts or state.sorts
        C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)
    end
    state.pumping = nil
    if restock == state then
        if not IsReviewPricing(state) then PrepareSelected() end
        if restock == state then UpdateRestockActions() end
    end
end

local function FindItemBuyout(key, need, priceLevels)
    local best, bestQuantity, bestUnitPrice
    -- For unstackable items, the row can show several available at the same price.
    local singleItem = C_Item.GetItemMaxStackSizeByID(key.itemID) == 1
    local count = C_AuctionHouse.GetNumItemSearchResults(key)
    for i = 1, count do
        local row = C_AuctionHouse.GetItemSearchResultInfo(key, i)
        if row and row.auctionID and row.auctionID > 0 and row.quantity > 0
            and row.buyoutAmount and row.buyoutAmount > 0 and not row.containsOwnerItem and not row.containsAccountItem then
            local quantity = singleItem and 1 or row.quantity
            if priceLevels then priceLevels[#priceLevels + 1] = row end
            if quantity <= need then
                local unitPrice = row.buyoutAmount / quantity
                if not best or unitPrice < bestUnitPrice or (unitPrice == bestUnitPrice and quantity > bestQuantity) then
                    best, bestQuantity, bestUnitPrice = row, quantity, unitPrice
                end
            end
        end
    end
    return best, count, bestQuantity
end

local function UpdateOilQuotes(state, entry, key, priceLevels, selected)
    table.sort(priceLevels, function(a, b) return a.buyoutAmount < b.buyoutAmount end)
    local levelIndex, usedAtPrice, costChange = 1, 0, 0
    for i = entry.index, entry.lastBottle do
        local bottle = state.entries[i]
        local level = priceLevels[levelIndex]
        local cost = level and level.buyoutAmount
        costChange = costChange + (cost or 0) - (bottle.total or 0)
        bottle.itemKey, bottle.quantity, bottle.total, bottle.quoted = key, cost and 1, cost, true
        bottle.failed = nil
        bottle.auctionID = i == entry.index and selected and selected.auctionID or nil
        SetRowQuote(bottle)
        if level then
            usedAtPrice = usedAtPrice + 1
            if usedAtPrice == level.quantity then
                levelIndex, usedAtPrice = levelIndex + 1, 0
            end
        end
    end
    UpdateRestockTotal(costChange)
end

local function ReadQuote(entry, commodity, key)
    if commodity then
        local first = C_AuctionHouse.GetCommoditySearchResultInfo(entry.itemID, 1)
        if first then
            local quantity, total = AuctionHouseUtil.AggregateSearchResultsByQuantity(entry.itemID, entry.need)
            if quantity > 0 and total > 0 then
                entry.quantity, entry.total, entry.commodity, entry.minPrice = quantity, total, true, first.unitPrice
                return true
            end
        end
        if not C_AuctionHouse.HasFullCommoditySearchResults(entry.itemID) then return false end
        entry.unpriced = first ~= nil
        return true
    end

    local priceLevels = entry.entry and entry.entry.lastBottle and {}
    local best, count, quantity = FindItemBuyout(key, entry.need, priceLevels)
    if priceLevels then
        if count == 0 and not C_AuctionHouse.HasFullItemSearchResults(key) then return false end
        entry.priceLevels, entry.itemKey = priceLevels, key
        return true
    end
    if best then
        entry.quantity, entry.total, entry.auctionID, entry.itemKey = quantity, best.buyoutAmount, best.auctionID, key
    elseif count > 0 then
        entry.unpriced = true
    else
        return C_AuctionHouse.HasFullItemSearchResults(key)
    end
    return true
end

local function SetRowItem(entry)
    entry.row.icon:SetTexture(C_Item.GetItemIconByID(entry.itemID) or 134400)
    entry.name = C_Item.GetItemNameByID(entry.itemID) or entry.label
end

local function MakeDockItemIcon(row, x)
    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(28, 28)
    icon:SetPoint("LEFT", x, 0)
    if windowSkin then
        windowSkin.SetIconCrop(icon, 0.08)
        windowSkin.QualityBorder(row, icon, 0.85, 0.85, 0.85)
    else
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local edge = row:CreateTexture(nil, "BACKGROUND")
        edge:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
        edge:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
        edge:SetColorTexture(0.85, 0.85, 0.85, 1)
    end
    return icon
end

local function AddDockRowStripe(row)
    local stripe = row:CreateTexture(nil, "BACKGROUND", nil, -1)
    stripe:SetColorTexture(1, 1, 1, 0.03)
    stripe:SetAllPoints()
    return stripe
end

local function BuildRestockRows(entries)
    local pane = dock.restockContent
    local rows = pane.rows
    local r, g, b = EllesmereUI.GetAccentColor()
    for i, entry in ipairs(entries) do
        local row = rows[i]
        if not row then
            row = CreateFrame("Frame", nil, pane)
            row:SetSize(CONTENT_WIDTH, ROW_HEIGHT - 4)
            row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
            row.stripe = AddDockRowStripe(row)
            row.highlight = row:CreateTexture(nil, "BACKGROUND")
            row.highlight:SetAllPoints()
            row.highlight:SetColorTexture(1, 1, 1, 0.08)
            row.accent = row:CreateTexture(nil, "ARTWORK")
            row.accent:SetPoint("TOPLEFT")
            row.accent:SetPoint("BOTTOMLEFT")
            row.accent:SetWidth(2)
            row.icon = MakeDockItemIcon(row, 7)
            row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            SetDockFont(row.name, 11)
            row.name:SetPoint("TOPLEFT", 43, -5)
            row.name:SetPoint("TOPRIGHT", -4, -4)
            row.name:SetJustifyH("LEFT")
            row.name:SetWordWrap(false)
            row.quote = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            SetDockFont(row.quote, 10)
            row.quote:SetPoint("BOTTOMLEFT", 43, 5)
            row.quote:SetPoint("BOTTOMRIGHT", -4, 4)
            row.quote:SetJustifyH("LEFT")
            row.quote:SetWordWrap(false)
            rows[i] = row
        end
        row.accent:SetColorTexture(r, g, b, 1)
        row.stripe:SetShown(i % 2 == 0)
        row.accent:Hide()
        row.highlight:Hide()
        row:SetAlpha(1)
        row:Show()
        entry.row, entry.index = row, i
        SetRowItem(entry)
        SetRowQuote(entry)
    end
    for i = #entries + 1, #rows do rows[i]:Hide() end
    local height = math.max(1, #entries * ROW_HEIGHT)
    pane:SetHeight(height)
    SizePurchaseWindow(height, REVIEW_TOP + REVIEW_BOTTOM)
    dock.restockScrollTo(0)
end

local function CollectRestockEntries()
    local state = restock
    state.collecting = true
    local entries, loading
    repeat
        state.rescan = nil
        local byID = {}
        entries = {}
        local _, pending = I.FindAuctionRestockShortage(settings, state.ignored, state.requested, nil,
            function(_, label, itemID, need, candidates, isOil)
                local entry = byID[itemID]
                if not entry then
                    entry = { label = label, itemID = itemID, preferredID = itemID, need = need, candidates = candidates }
                    entry.splitOil = isOil and C_Item.GetItemMaxStackSizeByID(itemID) == 1
                    byID[itemID] = entry
                    entries[#entries + 1] = entry
                elseif entry.candidates then
                    -- A substitute must also cover every reminder grouped into this row.
                    for i = #entry.candidates, 2, -1 do
                        if not candidates or not tContains(candidates, entry.candidates[i]) then
                            table.remove(entry.candidates, i)
                        end
                    end
                end
                entry.need = math.max(entry.need, need)
            end)
        loading = pending
    until not state.rescan
    state.collecting = nil

    if loading then
        dock.status:SetText(EllesmereUI.L("Loading item data..."))
        return
    end
    dock:UnregisterEvent(ITEM_DATA)
    local rows = state.entries
    for _, entry in ipairs(entries) do
        if entry.splitOil then
            local lastBottle = #rows + entry.need
            for _ = 1, entry.need do
                rows[#rows + 1] = {
                    label = entry.label, itemID = entry.itemID, preferredID = entry.itemID, need = 1,
                    lastBottle = lastBottle,
                }
            end
        else
            rows[#rows + 1] = entry
        end
    end
    BuildRestockRows(rows)
    dock.status:SetText(#entries == 0 and EllesmereUI.L("No Restock shortages.") or "")
    SelectNextEntry()
    PumpQuotes()
end

local function RequestSelectedCommodity(state)
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        dock:RegisterEvent(QUOTE_READY)
        return
    end
    dock:UnregisterEvent(QUOTE_READY)
    state.preparingCommodity = "search"
    dock:RegisterEvent(COMMODITY_RESULTS)
    dock:RegisterEvent(COMMODITY_RECEIVED)
    dock:RegisterEvent(QUOTE_ERROR)
    dock:RegisterEvent(QUOTE_DROPPED)
    C_AuctionHouse.RefreshCommoditySearchResults(state.listing.itemID)
end

local function ApplyPreparedQuantity(state)
    if restock ~= state or state.preparingCommodity ~= "received" then return end
    local entry = state.listing
    StopQuoteEvents()
    state.preparingCommodity, state.commodityUpdated = nil, nil
    local view = host.CommoditiesBuyFrame
    local display = view.BuyDisplay
    if not view:IsVisible() or InCombatLockdown() or view:IsProtected() or display:IsProtected()
        or not display.resultsLoaded or display:GetItemID() ~= entry.itemID then return end
    host:TriggerEvent(AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged, entry.need)
    local quantity, total = display:GetQuantitySelected(), display.TotalPrice:GetAmount()
    if entry.total then UpdateRestockTotal(-entry.total) end
    entry.quantity, entry.total = nil, nil
    if quantity > 0 and total > 0 then
        entry.quantity, entry.total = quantity, total
        UpdateRestockTotal(total)
    end
    SetRowQuote(entry)
    UpdateRestockActions()
end

local function ApplyPreparedItem(state, entry)
    if restock ~= state or state.listing ~= entry or state.preparingItem ~= "received" then return end
    if InCombatLockdown() then
        EllesmereUI.CombatQueue.Defer("RestockItemBuyout", function() ApplyPreparedItem(state, entry) end)
        return
    end
    local view = host.ItemBuyFrame
    if not view:IsVisible() or view:IsProtected() or view.ItemList:IsProtected() then return end

    local priceLevels = entry.lastBottle and {}
    local best, count, quantity = FindItemBuyout(entry.itemKey, entry.need, priceLevels)
    if not best and count == 0 and not C_AuctionHouse.HasFullItemSearchResults(entry.itemKey) then
        state.preparingItem = "search"
        return
    end
    if priceLevels then
        UpdateOilQuotes(state, entry, entry.itemKey, priceLevels, best)
    elseif best then
        UpdateRestockTotal(best.buyoutAmount - entry.total)
        entry.quantity, entry.total, entry.auctionID = quantity, best.buyoutAmount, best.auctionID
        SetRowQuote(entry)
    else
        UpdateRestockTotal(-entry.total)
        entry.quantity, entry.total, entry.auctionID = nil, nil, nil
        entry.unpriced = count > 0
        SetRowQuote(entry)
    end
    if not best then
        StopListingWatch()
        ReturnToBrowse()
        PumpQuotes()
        return
    end

    view.ItemList:SetSelectedEntry(best)
    state.preparingItem = nil
    dock:UnregisterEvent(ITEM_RESULTS)
    dock:UnregisterEvent(QUOTE_DROPPED)
    UpdateRestockActions()
end

local function PauseReviewPricing(state, entry)
    state.paused, state.retry, state.pending = true, entry, nil
    StopQuoteEvents()
    if entry.total then UpdateRestockTotal(-entry.total) end
    entry.failed, entry.quantity, entry.total = true, nil, nil
    SetRowQuote(entry)
    UpdateRestockActions()
end

local function ContinueAfterPurchase(state, entry, quantity)
    state.preparingListing = true
    StopListingWatch()
    if quantity < entry.need then
        if entry.total then UpdateRestockTotal(-entry.total) end
        entry.need = entry.need - quantity
        entry.quantity, entry.total, entry.quoted = nil, nil, nil
        entry.failed, entry.unpriced, entry.auctionID = nil, nil, nil
        state.retry = entry
        SetRowQuote(entry)
        UpdateRestockActions()
    else
        SelectNextEntry()
    end
    -- Let the native dialog finish its own success and refresh handlers first.
    C_Timer.After(0, function()
        if restock ~= state then return end
        ReturnToBrowse()
        PumpQuotes()
    end)
end

local function GetPurchaseTarget(state)
    local entry = state and state.listing
    if not entry or state.paused or IsReviewPricing(state) or state.submitting or state.delegationBlocked
        or not entry.total or InCombatLockdown() or not host:IsVisible() then return end
    local buyDialog = host.BuyDialog
    local buyout = StaticPopup_FindVisible and StaticPopup_FindVisible("BUYOUT_AUCTION")
    if buyDialog and buyDialog:IsVisible() then
        if entry.commodity and buyDialog.itemID == entry.itemID and buyDialog.quantity == entry.quantity then
            return buyDialog.BuyNowButton, buyDialog, state.confirmationPrice
        end
    elseif buyout then
        local data = buyout.data
        if not entry.commodity and data and data.auctionID == entry.auctionID
            and not issecretvalue(data.buyout) and data.buyout == entry.total then
            return buyout:GetButton1(), buyout, data.buyout
        end
    elseif entry.commodity then
        local view = host.CommoditiesBuyFrame
        local display = view.BuyDisplay
        if view:IsVisible() and display:GetItemID() == entry.itemID and display:GetQuantitySelected() == entry.quantity then
            return display.BuyButton, nil, display.TotalPrice:GetAmount()
        end
    else
        local view = host.ItemBuyFrame
        local selected = view:IsVisible() and view.ItemList:GetSelectedEntry()
        if selected and selected.auctionID == entry.auctionID
            and (selected.quantity == entry.quantity
                or (entry.quantity == 1 and C_Item.GetItemMaxStackSizeByID(entry.itemID) == 1))
            and not issecretvalue(selected.buyoutAmount) and selected.buyoutAmount == entry.total then
            return view.BuyoutFrame.BuyoutButton, nil, selected.buyoutAmount
        end
    end
end

local function CanDelegate(target, price)
    return target and not issecretvalue(price) and type(price) == "number" and price > 0 and price <= GetMoney()
        and target:IsVisible() and target:IsEnabled() and not target:IsForbidden()
        and target.HasAccessConstraints and not target:HasAccessConstraints()
        and target.HasAnyForbiddenAspects and Enum.ForbiddenAspect
        and not target:HasAnyForbiddenAspects(Enum.ForbiddenAspect.ScriptedInput)
end

local function RefreshPurchaseButtonSoon(state)
    if not state or state.refreshPurchaseButton then return end
    state.refreshPurchaseButton = true
    C_Timer.After(0, function()
        if restock ~= state then return end
        state.refreshPurchaseButton = nil
        UpdateRestockActions()
    end)
end

local function CreateSecurePurchaseButton()
    -- Blizzard's out-of-combat action template avoids protecting the dock's anchor chain.
    local visual = dock.reviewSearchButton
    local button = CreateFrame("Button", nil, visual, "InsecureActionButtonTemplate")
    button:SetAllPoints(visual)
    button:Hide()
    button:RegisterForClicks("LeftButtonUp")
    button:SetAttribute("useOnKeyDown", false)
    button:SetAttribute("type", "click")
    button:SetScript("PreClick", function(self)
        if InCombatLockdown() then return end
        local state = restock
        local target, dialog, price = GetPurchaseTarget(state)
        if not CanDelegate(target, price) or target ~= self.target or dialog ~= self.dialog or price ~= self.price
            or not dock.reviewSearchButton:IsVisible() or not dock.reviewSearchButton:IsMouseOver() then
            self:SetAttribute("clickbutton", nil)
            RefreshPurchaseButtonSoon(state)
            return
        end
        self:SetAttribute("clickbutton", target)
        if dialog then
            state.submitting = true
            if state.listing.commodity then
                state.commodityPurchase = { quantity = state.listing.quantity }
            end
        elseif state.commodityPresentation then
            state.requestingCommodityQuote = true
        elseif not state.listing.commodity then
            state.requestingItemBuyout = true
        end
    end)
    button:SetScript("PostClick", function()
        local state = restock
        if not state then return end
        state.requestingCommodityQuote, state.requestingItemBuyout = nil, nil
        RefreshPurchaseButtonSoon(state)
    end)
    return button
end

SyncPurchaseButton = function()
    if not dock or not dock.reviewSearchButton then return end
    local state, visual = restock, dock.reviewSearchButton
    local target, dialog, price = GetPurchaseTarget(state)
    local canUse = state and visual:IsVisible() and CanDelegate(target, price)
    local entry = state and state.entries[state.selected]
    local searching = state and (state.preparingListing or IsReviewPricing(state))
    local canSearch = state and not state.listing and host.BrowseResultsFrame:IsVisible()
        and (state.paused or (not searching and entry and entry.itemID))
    local label
    if state and state.paused then
        label = EllesmereUI.L("Retry")
    elseif searching or (dialog and price == nil) then
        label = EllesmereUI.L("Searching...")
    elseif dialog or (state and state.submitting) then
        label = EllesmereUI.L("Confirm")
    elseif state and state.listing and entry and entry.total then
        local total = canUse and price or entry.total
        label = EllesmereUI.Lf("Buy For %1$s", C_CurrencyInfo.GetCoinTextureString(total))
    else
        label = EllesmereUI.L("Search")
    end
    visual._label:SetText(label)
    SetActionEnabled(visual, canUse or canSearch)

    if not canUse then
        if state and state.itemBuyoutPresentation and not state.submitting then RestoreItemBuyout(state) end
        if securePurchaseButton and securePurchaseButton.target then
            securePurchaseButton.target, securePurchaseButton.dialog, securePurchaseButton.price = nil, nil, nil
            securePurchaseButton:SetAttribute("clickbutton", nil)
            securePurchaseButton:Hide()
        end
        return
    end

    if entry.total ~= price then
        UpdateRestockTotal(price - entry.total)
        entry.total = price
        SetRowQuote(entry)
    end
    if not securePurchaseButton then securePurchaseButton = CreateSecurePurchaseButton() end
    local button = securePurchaseButton
    local nativeDialogVisible = dialog and not state.itemBuyoutPresentation
        and not (state.commodityPresentation and state.commodityPresentation.dialog)
    local layer = nativeDialogVisible and dialog or visual
    button:SetFrameStrata(layer:GetFrameStrata())
    button:SetFrameLevel(layer:GetFrameLevel() + (nativeDialogVisible and 32 or 1))
    button.target, button.dialog, button.price = target, dialog, price
    button:SetAttribute("clickbutton", target)
    button:Show()
end

local function OnCommodityDialogShow(dialog)
    local state = restock
    local presentation = state and state.commodityPresentation
    if presentation and not presentation.dialog and state.requestingCommodityQuote and state.listing
        and not InCombatLockdown() and CanConcealFrame(dialog) and CanConcealFrame(host.DialogOverlay)
        and dialog.itemID == state.listing.itemID and dialog.quantity == state.listing.quantity then
        presentation.dialog = ConcealFrame(dialog, true)
        presentation.overlay = ConcealFrame(host.DialogOverlay)
    end
    if state and state.listing then RefreshPurchaseButtonSoon(state) end
end

local function OnPurchaseDialogHide(dialog)
    local state = restock
    local itemBuyout = state and state.itemBuyoutPresentation
    if itemBuyout and itemBuyout.frame == dialog then RestoreItemBuyout(state) end
    local presentation = state and state.commodityPresentation
    if presentation and presentation.dialog and presentation.dialog.frame == dialog then
        local function RestoreDialog()
            if state.commodityPresentation ~= presentation or not presentation.dialog then return end
            RestoreFrame(presentation.overlay)
            RestoreFrame(presentation.dialog)
            presentation.overlay, presentation.dialog = nil, nil
        end
        if InCombatLockdown() then
            EllesmereUI.CombatQueue.Defer("RestockCommodityDialog", RestoreDialog)
        else
            RestoreDialog()
        end
    end
    if not state or not state.listing then return end
    state.submitting, state.confirmationPrice = nil, nil
    RefreshPurchaseButtonSoon(state)
end

local function OnItemBuyoutShow(which)
    local state = restock
    if which ~= "BUYOUT_AUCTION" or not state or not state.listing then return end
    local dialog = StaticPopup_FindVisible(which)
    if dialog and not hookedBuyouts[dialog] and not dialog:IsForbidden() then
        hookedBuyouts[dialog] = true
        dialog:HookScript("OnHide", OnPurchaseDialogHide)
    end
    if state.requestingItemBuyout and not state.itemBuyoutPresentation and CanConcealFrame(dialog) then
        local target, confirmation, price = GetPurchaseTarget(state)
        if confirmation == dialog and CanDelegate(target, price) then
            state.itemBuyoutPresentation = ConcealFrame(dialog, true)
            state.itemBuyoutPresentation.data = dialog.data
        end
    end
    RefreshPurchaseButtonSoon(state)
end

local function OnRestockEvent(_, event, value, success)
    local state = restock
    if not state then
        if familyState then OnFamilyEvent(event, value, success) end
        return
    end
    if event == ITEM_DATA then
        if state.requested[value] ~= true then return end
        state.requested[value] = success and "loaded" or false
        if state.collecting then
            state.rescan = true
            return
        end
        for _, requested in pairs(state.requested) do
            if requested == true then return end
        end
        CollectRestockEntries()
        return
    end
    if event == QUOTE_READY then
        dock:UnregisterEvent(QUOTE_READY)
        if state.preparingCommodity == "queued" then RequestSelectedCommodity(state) else PumpQuotes() end
        return
    end
    local listing = state.listing
    if listing then
        if state.preparingItem and event == ITEM_RESULTS then
            if state.preparingItem == "search" and value and AuctionHouseUtil.CompareItemKeys(value, listing.itemKey) then
                state.preparingItem = "received"
                C_Timer.After(0, function() ApplyPreparedItem(state, listing) end)
            end
        elseif event == COMMODITY_PURCHASED and listing.commodity and listing.itemID == value and success and success > 0 then
            ContinueAfterPurchase(state, listing, success)
        elseif event == COMMODITY_SUCCEEDED then
            local purchase = state.commodityPurchase
            if purchase and not purchase.succeeded then
                purchase.succeeded = true
                -- Prefer the item-specific event's quantity if both notifications arrive together.
                C_Timer.After(0, function()
                    if restock == state and state.listing == listing and state.commodityPurchase == purchase then
                        ContinueAfterPurchase(state, listing, purchase.quantity)
                    end
                end)
            end
        elseif event == ITEM_PURCHASED and listing.auctionID == value then
            ContinueAfterPurchase(state, listing, listing.quantity)
        elseif event == ACTION_BLOCKED or event == ACTION_FORBIDDEN then
            if value == addonName then
                state.submitting, state.commodityPurchase, state.delegationBlocked = nil, nil, true
                if state.commodityPresentation then
                    state.useNativeCommodityPage = true
                    C_Timer.After(0, function()
                        if restock ~= state or state.listing ~= listing then return end
                        StopListingWatch()
                        UpdateRestockActions()
                    end)
                else
                    RefreshPurchaseButtonSoon(state)
                end
            end
        elseif (state.preparingItem or state.preparingCommodity == "search")
            and (event == QUOTE_ERROR or event == QUOTE_DROPPED) then
            StopListingWatch()
            ReturnToBrowse()
            PauseReviewPricing(state, listing)
        elseif event == PRICE_UPDATED or event == PRICE_UNAVAILABLE or event == PURCHASE_FAILED
            or event == "PLAYER_MONEY" or event == QUOTE_ERROR then
            if event == PRICE_UPDATED and not issecretvalue(success) and type(success) == "number" then
                state.confirmationPrice = success
            elseif event == PURCHASE_FAILED or event == PRICE_UNAVAILABLE or event == QUOTE_ERROR then
                state.submitting, state.commodityPurchase = nil, nil
            end
            RefreshPurchaseButtonSoon(state)
            local presentation = state.commodityPresentation
            local quote = presentation and presentation.dialog
            if quote and (event == PRICE_UPDATED or event == PRICE_UNAVAILABLE or event == PURCHASE_FAILED) then
                local dialog = quote.frame
                C_Timer.After(0, function()
                    if restock == state and state.listing == listing and state.commodityPresentation == presentation
                        and presentation.dialog == quote and dialog:IsVisible() and CanConcealFrame(dialog)
                        and not InCombatLockdown() and (event ~= PRICE_UPDATED or dialog.OkayButton:IsShown()) then
                        dialog:Hide()
                    end
                end)
            end
        elseif state.preparingCommodity == "search" then
            if event == COMMODITY_RESULTS and listing.itemID == value then
                state.commodityUpdated = true
            elseif event == COMMODITY_RECEIVED and state.commodityUpdated then
                state.preparingCommodity = "received"
                C_Timer.After(0, function() ApplyPreparedQuantity(state) end)
            end
        end
        return
    end

    local quote = state.pending
    if not quote then return end
    local entry = quote.entry
    if event == COMMODITY_RESULTS then
        if quote.itemID ~= value then return end
        state.commodityUpdated = true
        if not ReadQuote(quote, true) then return end
    elseif event == COMMODITY_RECEIVED then
        -- This notification has no item ID, so wait for the matching update first.
        if not state.commodityUpdated or not ReadQuote(quote, true) then return end
    elseif event == ITEM_RESULTS then
        if not value or value.itemID ~= quote.itemID or not ReadQuote(quote, false, value) then return end
    else
        PauseReviewPricing(state, entry)
        return
    end
    StopQuoteEvents()
    state.pending = nil
    if quote.priceLevels then
        UpdateOilQuotes(state, entry, quote.itemKey, quote.priceLevels)
        PumpQuotes()
        return
    end

    local best = entry.bestQuote
    if quote.total and (not best or quote.quantity > best.quantity
        or (quote.quantity == best.quantity and quote.total < best.total)) then
        best = quote
    end
    entry.unpriced = entry.unpriced or quote.unpriced
    local nextCandidate = (entry.candidateIndex or 1) + 1
    if entry.candidates and entry.candidates[nextCandidate] then
        entry.candidateIndex, entry.bestQuote = nextCandidate, best
        state.retry = entry
        PumpQuotes()
        return
    end

    entry.candidateIndex, entry.bestQuote = nil, nil
    if best then
        if entry.itemID ~= best.itemID then
            entry.itemID = best.itemID
            SetRowItem(entry)
        end
        entry.quantity, entry.total = best.quantity, best.total
        entry.commodity, entry.minPrice = best.commodity, best.minPrice
        entry.auctionID, entry.itemKey = best.auctionID, best.itemKey
    end
    entry.quoted = true
    SetRowQuote(entry)
    if entry.total and entry.index >= state.selected then UpdateRestockTotal(entry.total) end
    PumpQuotes()
end

PrepareSelected = function()
    local state = restock
    if not state or state.listing or state.paused or IsReviewPricing(state) or InCombatLockdown()
        or host:IsProtected() or not host.BrowseResultsFrame:IsVisible() then return end
    local entry = state.entries[state.selected]
    while entry and entry.quoted and not entry.total and not entry.failed do
        SelectNextEntry()
        entry = state.entries[state.selected]
    end
    state.preparingListing = nil
    if not entry or not entry.total or not host.SelectBrowseResult then return end
    local view = entry.commodity and host.CommoditiesBuyFrame or host.ItemBuyFrame
    if not view or view:IsProtected() or not view.ItemList or view.ItemList:IsProtected() then return end
    if entry.commodity then
        local display = view.BuyDisplay
        if not display or display:IsProtected() or not host.TriggerEvent or not AuctionHouseFrameMixin
            or not AuctionHouseFrameMixin.Event or not AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged
            or not C_AuctionHouse.RefreshCommoditySearchResults then return end
    elseif (not entry.auctionID and not entry.lastBottle)
        or not view.ItemList.SetSelectedEntry or not AuctionHouseUtil.CompareItemKeys then
        return
    end
    local key = entry.itemKey or C_AuctionHouse.MakeItemKey(entry.itemID)
    local info = C_AuctionHouse.GetItemKeyInfo(key)
    if not info or info.isCommodity ~= (entry.commodity == true) then return end

    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        state.preparingListing = true
        dock:RegisterEvent(QUOTE_READY)
        return
    end
    dock:UnregisterEvent(QUOTE_READY)
    state.listing = entry
    state.delegationBlocked = nil
    dock:RegisterEvent(entry.commodity and COMMODITY_PURCHASED or ITEM_PURCHASED)
    if entry.commodity then
        dock:RegisterEvent(COMMODITY_SUCCEEDED)
        dock:RegisterEvent(PRICE_UPDATED)
        dock:RegisterEvent(PRICE_UNAVAILABLE)
        dock:RegisterEvent(PURCHASE_FAILED)
    else
        -- Opening Blizzard's item list already refreshes its results.
        state.preparingItem = "search"
        dock:RegisterEvent(ITEM_RESULTS)
        dock:RegisterEvent(QUOTE_DROPPED)
        dock:RegisterEvent(QUOTE_ERROR)
    end
    dock:RegisterEvent(ACTION_BLOCKED)
    dock:RegisterEvent(ACTION_FORBIDDEN)
    dock:RegisterEvent("PLAYER_MONEY")
    if not entry.commodity or not PresentCommodityInBrowse(state, view, entry) then
        host:SelectBrowseResult({ itemKey = key, minPrice = entry.minPrice or entry.total })
    end
    if restock ~= state or state.listing ~= entry then return end
    if not view:IsVisible() then
        StopListingWatch()
        return
    end
    if entry.commodity then
        state.preparingCommodity = "queued"
        RequestSelectedCommodity(state)
    end
end

local function SearchSelected()
    local state = restock
    if not state or InCombatLockdown() or not CanSearch()
        or (not state.paused and (state.preparingListing or IsReviewPricing(state))) then return end
    if state.paused then
        state.paused, state.retry.failed = nil, nil
        SetRowQuote(state.retry)
        PumpQuotes()
        return
    end
    PrepareSelected()
    if restock ~= state then return end
    UpdateRestockActions()
    if state.preparingListing or state.listing then return end
    local entry = state.entries[state.selected]
    if entry and entry.itemID then
        SendSearch({ C_AuctionHouse.MakeItemKey(entry.itemID) }, { [entry.itemID] = true })
    end
end

local function MakeRestockButton(parent, text, width, point, x, y, onClick)
    local button
    if windowSkin then
        button = CreateFrame("Button", nil, parent)
        button:SetSize(width, 26)
        local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("CENTER")
        label:SetText(text)
        button._label = label
        button:SetFontString(label)
        windowSkin.Button(button)
        windowSkin.StateButtonLabel(button)
    else
        button = EllesmereUI.MakeActionButton(parent, EllesmereUI.EXPRESSWAY, text, 1, 1, 1,
            { w = width, square = true, secondary = true, hoverA = 0.65 })
    end
    SetDockFont(button._label, 12)
    button:SetHeight(26)
    button:SetPoint(point, x, y)
    button:SetScript("OnClick", onClick)
    return button
end

local function BuildRestockPane()
    local pane = CreateFrame("Frame", nil, dock)
    pane:SetAllPoints()
    dock.restockPane = pane
    dock.reviewSearchButton = MakeRestockButton(pane, EllesmereUI.L("Searching..."), REVIEW_BUTTON_WIDTH, "BOTTOMLEFT", 10, 10, SearchSelected)
    MakeRestockButton(pane, CANCEL, REVIEW_CANCEL_WIDTH, "BOTTOMRIGHT", -10, 10, CloseRestock)
    local skipOffset = 10 + REVIEW_CANCEL_WIDTH + REVIEW_BUTTON_GAP
    dock.nextButton = MakeRestockButton(pane, EllesmereUI.L("Skip"), REVIEW_SKIP_WIDTH, "BOTTOMRIGHT", -skipOffset, 10, function()
        local state = restock
        if not state or state.preparingListing or IsReviewPricing(state)
            or state.submitting or not state.entries[state.selected] then return end
        state.preparingListing = true
        StopListingWatch()
        SelectNextEntry()
        ReturnToBrowse()
        PumpQuotes()
    end)
    local footer = CreateFrame("Frame", nil, pane)
    footer:SetPoint("BOTTOMLEFT", 10, 42)
    footer:SetPoint("BOTTOMRIGHT", -10, 42)
    footer:SetHeight(23)
    local divider = footer:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("TOPLEFT")
    divider:SetPoint("TOPRIGHT")
    divider:SetHeight(1)
    divider:SetColorTexture(1, 1, 1, 0.13)
    local label = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetDockFont(label, 11)
    label:SetTextColor(0.75, 0.75, 0.75)
    label:SetPoint("TOPLEFT", 2, -7)
    label:SetText(EllesmereUI.L("Total cost"))
    local value = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetDockFont(value, 13)
    value:SetPoint("TOPLEFT", label, "TOPRIGHT", 8, 1)
    value:SetPoint("TOPRIGHT", -2, -6)
    value:SetJustifyH("RIGHT")
    dock.restockTotal = value

    local scroll = CreateFrame("ScrollFrame", nil, pane)
    scroll:SetPoint("TOPLEFT", 10, -REVIEW_TOP)
    scroll:SetPoint("BOTTOMRIGHT", -10, REVIEW_BOTTOM)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(CONTENT_WIDTH, 1)
    content.rows = {}
    scroll:SetScrollChild(content)
    local _, scrollTo = EllesmereUI.AttachSmoothScrollbar(scroll, { child = content, step = ROW_HEIGHT, rightInset = 0 })
    dock.restockScroll, dock.restockContent, dock.restockScrollTo = scroll, content, scrollTo
end

local function OpenRestock()
    if restock or not enabled then return end
    if not host.BrowseResultsFrame or not host.BrowseResultsFrame:IsVisible() then
        dock.status:SetText(EllesmereUI.L("Open the Auction House Buy list to search."))
        return
    end
    if not C_AuctionHouse.SendSearchQuery or not C_AuctionHouse.GetCommoditySearchResultInfo
        or not C_AuctionHouse.GetNumItemSearchResults or not C_AuctionHouse.GetItemSearchResultInfo
        or not C_AuctionHouse.HasFullCommoditySearchResults or not C_AuctionHouse.HasFullItemSearchResults
        or not AuctionHouseUtil or not AuctionHouseUtil.AggregateSearchResultsByQuantity then
        dock.status:SetText(ERR_AUCTION_DATABASE_ERROR)
        return
    end
    if not dock.restockPane then BuildRestockPane() end
    StopFamilyUpdates()
    restock = {
        entries = {}, requested = {}, ignored = {}, selected = 0, quoteIndex = 1, total = 0,
        sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } },
        itemSorts = { { sortOrder = Enum.AuctionHouseSortOrder.Buyout, reverseSort = false } },
    }
    dock.families:Hide()
    dock.restockButton:Hide()
    dock.restockPane:Show()
    dock.status:ClearAllPoints()
    dock.status:SetPoint("TOPLEFT", 12, -REVIEW_TOP)
    dock.status:SetPoint("TOPRIGHT", -12, -REVIEW_TOP)
    dock.status:SetText("")
    BuildRestockRows(restock.entries)
    UpdateRestockTotal(0)
    UpdateRestockActions()
    dock:RegisterEvent(ITEM_DATA)
    CollectRestockEntries()
end

local FAMILY_HEADER_HEIGHT, FAMILY_ROW_HEIGHT = 22, 42

local function MakeFamilyText(parent)
    local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetDockFont(text, 11)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    return text
end

local function MakeFamilySection(parent)
    local section = CreateFrame("Frame", nil, parent)
    section:SetSize(CONTENT_WIDTH, FAMILY_HEADER_HEIGHT)
    section.title = MakeFamilyText(section)
    section.title:SetTextColor(0.7, 0.7, 0.7)
    section.title:SetPoint("LEFT", 2, 0)
    section.title:SetMaxLines(1)
    local line = section:CreateTexture(nil, "ARTWORK")
    line:SetPoint("LEFT", section.title, "RIGHT", 6, 0)
    line:SetPoint("RIGHT", -2, 0)
    line:SetHeight(1)
    line:SetColorTexture(0.7, 0.7, 0.7, 0.2)
    return section
end

local function MakeFamilyRow(parent)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(CONTENT_WIDTH, FAMILY_ROW_HEIGHT)
    row.stripe = AddDockRowStripe(row)
    row.icon = MakeDockItemIcon(row, 3)
    row.search = MakeRestockButton(row, EllesmereUI.L("Search"), 64, "TOPRIGHT", 0, -5, SearchFamily)
    row.search:SetHeight(21)
    SetDockFont(row.search._label, 11)
    row.title = MakeFamilyText(row)
    row.title:SetPoint("TOPLEFT", 39, -8)
    row.title:SetPoint("RIGHT", row.search, "LEFT", -9, 0)
    row.detail = MakeFamilyText(row)
    row.detail:SetPoint("BOTTOMLEFT", 39, 7)
    row.detail:SetPoint("BOTTOMRIGHT", -80, 7)
    row.detail:SetTextColor(0.7, 0.7, 0.7)
    row.stockStatus = CreateFrame("Frame", nil, row)
    row.stockStatus:SetSize(76, 12)
    row.stockStatus:SetPoint("TOP", row.search, "BOTTOM", 0, -2)
    local dot, texture = EllesmereUI.MakeStatusDot(row.stockStatus, 1, 1, 1)
    dot:SetPoint("LEFT")
    row.stockDot = texture
    row.stock = MakeFamilyText(row.stockStatus)
    row.stock:SetPoint("LEFT", dot, "RIGHT", 4, 0)
    row.stock:SetPoint("RIGHT")
    row:EnableMouseMotion(true)
    row:SetScript("OnEnter", function(self)
        EllesmereUI.ShowWidgetTooltip(self, self.displayName .. "\n" .. self.displayDetail)
    end)
    row:SetScript("OnLeave", EllesmereUI.HideWidgetTooltip)
    return row
end

local function UpdateFamilyStock(row)
    if not row.eligible then return end
    local count = I.CountAuctionRestockStock(row.eligible)
    if row.bagCount ~= count then
        row.bagCount = count
        row.stock:SetText(EllesmereUI.Lf("%d in stock", count))
        row.stockStatus:SetWidth(math.min(76, 13 + math.ceil(row.stock:GetUnboundedStringWidth() or 0)))
    end
    local belowMinimum = count < row.minimum
    if row.belowMinimum ~= belowMinimum then
        row.belowMinimum = belowMinimum
        local colors = EllesmereUI.STATUS_COLORS
        local color = belowMinimum and colors.amber or colors.green
        row.stock:SetTextColor(color[1], color[2], color[3])
        row.stockDot:SetColorTexture(color[1], color[2], color[3], 1)
    end
end

local function LayoutFamilySections(sections, byKey)
    local content = dock.familyContent
    local offset, rowIndex = 0, 0
    for key, section in pairs(content.sections) do
        if not byKey[key] then section:Hide() end
    end
    for _, group in ipairs(sections) do
        local key = group.key
        local section = content.sections[key]
        if not section then
            section = MakeFamilySection(content)
            content.sections[key] = section
        end
        section.title:SetText(key == "wellFedFood" and EllesmereUI.L("Food") or group.title)
        section:ClearAllPoints()
        section:SetPoint("TOPLEFT", 0, -offset)
        section:Show()
        offset = offset + FAMILY_HEADER_HEIGHT
        for index, family in ipairs(group) do
            rowIndex = rowIndex + 1
            local row = content.rows[rowIndex]
            if not row then
                row = MakeFamilyRow(content)
                content.rows[rowIndex] = row
            end
            row.stripe:SetShown(index % 2 == 0)
            local id = not family.loading and family.itemID
            row.displayName = (id and C_Item.GetItemNameByID(id)) or family.label
            row.displayDetail = id and (family.preferred and EllesmereUI.Lf("Favorite - %s", family.label)
                or EllesmereUI.Lf("Default - %s", family.label))
                or (family.loading and EllesmereUI.L("Loading item data...") or EllesmereUI.L("No usable item at your level."))
            row.icon:SetTexture((id and C_Item.GetItemIconByID(id)) or group.texture)
            row.title:SetText(row.displayName)
            row.detail:SetText(row.displayDetail)
            row.eligible, row.minimum = family.eligible, family.minimum
            row.stockStatus:SetShown(row.eligible ~= nil)
            UpdateFamilyStock(row)
            if row.search.sources ~= family.sources then
                row.search.sources = family.sources
                row.search.itemKeys, row.search.itemIDs = nil, nil
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -offset)
            row:Show()
            offset = offset + FAMILY_ROW_HEIGHT
        end
        offset = offset + 8
    end
    for i = rowIndex + 1, #content.rows do content.rows[i]:Hide() end
    content.empty:SetShown(rowIndex == 0)
    local height = math.max(30, offset)
    content:SetHeight(height)
    SizePurchaseWindow(height, BROWSE_TOP + BROWSE_BOTTOM)
    dock.familyScrollTo(dock.families:GetVerticalScroll())
    return rowIndex
end

RefreshFamilySections = function(level)
    if not familyState then familyState = { requested = {}, level = UnitLevel("player") } end
    local state = familyState
    state.level = level or state.level
    state.scanning = true
    local sections, byKey
    dock:RegisterEvent(ITEM_DATA)
    repeat
        state.rescan = nil
        sections, byKey = {}, {}
        I.VisitAuctionRestockDefaults(settings, state.requested, state.level,
            function(section, title, texture, key, label, sources, itemID, loading, eligible, minimum, preferred)
                local group = byKey[section]
                if not group then
                    group = { key = section, title = title, texture = texture }
                    byKey[section] = group
                    sections[#sections + 1] = group
                end
                if key == "wellFedFood:spellPower" then label = EllesmereUI.L("Spell Power") end
                group[#group + 1] = {
                    label = label, sources = sources, itemID = itemID, loading = loading, eligible = eligible,
                    minimum = minimum, preferred = preferred,
                }
            end)
    until not state.rescan or familyState ~= state
    if familyState ~= state then return end
    state.scanning = nil
    state.rowCount = LayoutFamilySections(sections, byKey)
    if state.rowCount > 0 then
        dock:RegisterEvent(PLAYER_LEVEL)
        dock:RegisterEvent(BAG_UPDATE)
    else
        dock:UnregisterEvent(PLAYER_LEVEL)
        dock:UnregisterEvent(BAG_UPDATE)
    end
    for _, requested in pairs(state.requested) do
        if requested == true then return end
    end
    dock:UnregisterEvent(ITEM_DATA)
end

OnFamilyEvent = function(event, value, success)
    local state = familyState
    if event == PLAYER_LEVEL then
        RefreshFamilySections(value)
    elseif event == BAG_UPDATE then
        for i = 1, state.rowCount or 0 do UpdateFamilyStock(dock.familyContent.rows[i]) end
    elseif event == ITEM_DATA and state.requested[value] == true then
        state.requested[value] = success and "loaded" or false
        if state.scanning then
            state.rescan = true
            return
        end
        for _, requested in pairs(state.requested) do
            if requested == true then return end
        end
        RefreshFamilySections()
    end
end

local function BuildFamilySections()
    local scroll = CreateFrame("ScrollFrame", nil, dock)
    scroll:SetPoint("TOPLEFT", 10, -BROWSE_TOP)
    scroll:SetPoint("BOTTOMRIGHT", -10, BROWSE_BOTTOM)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(CONTENT_WIDTH, 1)
    content.sections, content.rows = {}, {}
    content.empty = MakeFamilyText(content)
    content.empty:SetPoint("TOPLEFT", 2, -6)
    content.empty:SetPoint("TOPRIGHT", -2, -6)
    content.empty:SetWordWrap(true)
    content.empty:SetText(EllesmereUI.L("No searchable Restock families enabled."))
    scroll:SetScrollChild(content)
    local _, scrollTo = EllesmereUI.AttachSmoothScrollbar(scroll, { child = content, step = 60, rightInset = 0 })
    dock.families, dock.familyContent, dock.familyScrollTo = scroll, content, scrollTo
end

function I.InvalidateAuctionRestockFamilies(resetReview)
    if resetReview and restock then
        CloseRestock()
    elseif familyState then
        RefreshFamilySections()
    end
end

local function BuildDockHeader()
    -- The skin engine restyles the shell's own textures; keep header art on its child.
    local header = CreateFrame("Frame", nil, dock)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:SetHeight(25)

    local logo = header:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\EllesmereUI\\media\\eg-logo.tga")
    logo:SetSize(18, 18)
    logo:SetPoint("LEFT", 10, 0)

    local cog = CreateFrame("Button", nil, header)
    cog:SetSize(16, 16)
    cog:SetPoint("RIGHT", -31, 0)
    cog:SetHitRectInsets(-4, -4, -4, -4)
    cog:SetNormalTexture(EllesmereUI.COGS_ICON)
    cog:GetNormalTexture():SetAlpha(0.65)
    cog:SetHighlightTexture(EllesmereUI.COGS_ICON, "ADD")
    cog:SetScript("OnEnter", function(button)
        EllesmereUI.ShowWidgetTooltip(button, EllesmereUI.L("Restock Options"))
    end)
    cog:SetScript("OnLeave", EllesmereUI.HideWidgetTooltip)
    cog:SetScript("OnClick", function()
        EllesmereUI.HideWidgetTooltip()
        if EllesmereUI.NavigateToElementSettings then
            EllesmereUI:NavigateToElementSettings("EllesmereUIAuraBuffReminders", "Restock")
        end
    end)

    local close = CreateFrame("Button", nil, header)
    close:SetSize(18, 18)
    close:SetPoint("RIGHT", -5, 0)
    if windowSkin then
        windowSkin.CloseButton(close)
    else
        local label = close:CreateFontString(nil, "OVERLAY")
        SetDockFont(label, 15)
        label:SetPoint("CENTER")
        label:SetText("\195\151")
    end
    close:SetScript("OnClick", CloseDialog)
    dock.CloseButton = close

    local title = header:CreateFontString(nil, "OVERLAY")
    SetDockFont(title, 12)
    title:SetPoint("LEFT", 54, 0)
    title:SetPoint("RIGHT", -54, 0)
    title:SetJustifyH("CENTER")
    title:SetWordWrap(false)
    title:SetText(EllesmereUI.L("Restock"))
end

local function ResolvePurchaseSkin()
    local modules = EllesmereUI._ModuleNS
    local skinModule = modules and modules.EllesmereUIBlizzardSkin
    local skin = skinModule and skinModule.WSkin
    local style = skin and skin.GetStyle("auctionhouse")
    if style == "eui" or style == "modern" then
        if not skin.Theme.fontPath then skin.ResolveTheme() end
        return skin
    end
end

local function BuildDockShell()
    if windowSkin then
        windowSkin.Shell("auctionhouse", dock, { bottomBar = 40 })
        return
    end

    local background = dock:CreateTexture(nil, "BACKGROUND", nil, -6)
    background:SetAllPoints()
    background:SetColorTexture(0.08, 0.08, 0.08, 0.97)
    EllesmereUI.PP.CreateBorder(dock, 0.2, 0.2, 0.2, 1, 1, "OVERLAY", 1)
    local top = dock:CreateTexture(nil, "BACKGROUND", nil, -5)
    top:SetPoint("TOPLEFT")
    top:SetPoint("TOPRIGHT")
    top:SetHeight(25)
    top:SetColorTexture(0, 0, 0, 0.5)
    local bottom = dock:CreateTexture(nil, "BACKGROUND", nil, -5)
    bottom:SetPoint("BOTTOMLEFT")
    bottom:SetPoint("BOTTOMRIGHT")
    bottom:SetHeight(40)
    bottom:SetColorTexture(0, 0, 0, 0.5)
end

local function OpenDialog()
    if not enabled or not host:IsVisible() or not host.BrowseResultsFrame or not host.BrowseResultsFrame:IsVisible() then return end
    if dock and dock:IsShown() then return end
    if not dock then
        -- As a child, Restock follows the Auction House when Blizzard raises it.
        dock = CreateFrame("Frame", "EllesmereUIAuctionRestockWindow", host)
        if windowSkin then windowSkin.ExemptWalk(dock) end
        dock:Hide()
        dock:SetWidth(DOCK_WIDTH)
        dock:SetClampedToScreen(true)
        dock:EnableMouse(true)
        dock:SetScript("OnEvent", OnRestockEvent)

        BuildDockShell()
        BuildDockHeader()
        dock.restockButton = MakeRestockButton(dock, EllesmereUI.L("Restock"), BUTTON_WIDTH, "BOTTOM", 0, 10, OpenRestock)
        dock.status = dock:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        SetDockFont(dock.status, 10)
        dock.status:SetPoint("BOTTOMLEFT", 10, 43)
        dock.status:SetPoint("BOTTOMRIGHT", -10, 43)
        BuildFamilySections()
    end

    EllesmereUI.AnchorPurchaseDialog(dock, host, true)
    dock.status:SetText("")
    if launcher then launcher:Hide() end
    dock:Show()
    RefreshFamilySections()
end

RefreshLauncher = function()
    local browse = host and host.BrowseResultsFrame
    local visible = enabled and browse and host:IsVisible() and browse:IsVisible() and not (dock and dock:IsShown())
    if not visible then
        if launcher then launcher:Hide() end
        return
    end
    if not launcher then
        windowSkin = ResolvePurchaseSkin()
        launcher = MakeRestockButton(host, EllesmereUI.L("Restock"), 100, "TOPLEFT", 0, 0, OpenDialog)
        if windowSkin then windowSkin.ExemptWalk(launcher) end
        launcher:SetClampedToScreen(true)
    end
    EllesmereUI.AnchorPurchaseDialog(launcher, host, true)
    launcher:Show()
end

CloseDialog = function()
    if not dock or not dock:IsShown() then return end
    StopFamilyUpdates()
    dock:Hide()
    if restock then CloseRestock() end
    RefreshLauncher()
end

local function HideDock()
    CloseDialog()
    ClearPreset()
    if launcher then launcher:Hide() end
end

local function AttachDock()
    local frame = _G.AuctionHouseFrame
    if not frame then return end
    host = frame
    if loader then loader:UnregisterEvent("ADDON_LOADED") end
    host:HookScript("OnShow", RefreshLauncher)
    host:HookScript("OnHide", HideDock)
    host:HookScript("OnSizeChanged", ResizeVisibleDialog)
    local quantityEvent = AuctionHouseFrameMixin and AuctionHouseFrameMixin.Event
        and AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged
    if quantityEvent and host.TriggerEvent then
        hooksecurefunc(host, "TriggerEvent", function(_, event)
            if event == quantityEvent and restock and restock.listing then RefreshPurchaseButtonSoon(restock) end
        end)
    end
    local itemList = host.ItemBuyFrame and host.ItemBuyFrame.ItemList
    if itemList and itemList.SetSelectedEntry then
        hooksecurefunc(itemList, "SetSelectedEntry", function()
            if restock and restock.listing then RefreshPurchaseButtonSoon(restock) end
        end)
    end
    if host.BuyDialog then
        host.BuyDialog:HookScript("OnShow", OnCommodityDialogShow)
        host.BuyDialog:HookScript("OnHide", OnPurchaseDialogHide)
    end
    if StaticPopup_Show and StaticPopup_FindVisible then
        hooksecurefunc("StaticPopup_Show", OnItemBuyoutShow)
    end
    local browse = host.BrowseResultsFrame
    if browse and browse.ItemList and browse.ItemList.UpdateTableBuilderLayout then
        browse:HookScript("OnShow", function()
            RefreshSortButtons()
            if restock then
                StopListingWatch()
                UpdateRestockActions()
            end
            RefreshLauncher()
        end)
        browse:HookScript("OnHide", function()
            if restock and restock.listing then
                UpdateRestockActions()
            else
                CloseDialog()
            end
            if launcher then launcher:Hide() end
        end)
        if host.SetDisplayMode then
            hooksecurefunc(host, "SetDisplayMode", function()
                if not restock or browse:IsVisible() then return end
                if restock.commodityPresentation then
                    RestoreCommodityPresentation(restock, true)
                    StopListingWatch()
                    CloseDialog()
                    return
                end
                local commodities, items = host.CommoditiesBuyFrame, host.ItemBuyFrame
                if not ((commodities and commodities:IsVisible()) or (items and items:IsVisible())) then
                    CloseDialog()
                end
            end)
        end
        hooksecurefunc(browse.ItemList, "UpdateTableBuilderLayout", RefreshSortButtons)
        hooksecurefunc(browse.ItemList, "RefreshScrollFrame", ApplyPresetResults)
        hooksecurefunc(browse, "UpdateBrowseResults", function()
            if presetKeys and not hasPresetResults then
                hasPresetResults = true
                ApplyPresetResults()
            end
        end)
        hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", ClearPreset)
        hooksecurefunc(C_AuctionHouse, "SearchForFavorites", ClearPreset)
        hooksecurefunc(C_AuctionHouse, "SearchForItemKeys", function(keys)
            if (presetKeys or restock) and keys ~= presetKeys then ClearPreset() end
        end)
    end
    RefreshLauncher()
end

function I.RefreshRestockAuctionDock(config)
    local changed = settings ~= config
    settings = config
    local wanted = config.enabled ~= false and config.auctionSpellPowerFood == true
        and I.VisitAuctionRestockDefaults and I.FindAuctionRestockShortage and I.CountAuctionRestockStock
        and EllesmereUI.AttachSmoothScrollbar and EllesmereUI.MakeStatusDot and EllesmereUI.STATUS_COLORS
        and EllesmereUI.AnchorPurchaseDialog
        and C_AuctionHouse and C_AuctionHouse.SearchForItemKeys and C_AuctionHouse.MakeItemKey
        and C_AuctionHouse.IsThrottledMessageSystemReady and Enum.AuctionHouseSortOrder
        and Enum.AuctionHouseSortOrder.Price ~= nil
    wanted = not not wanted
    if wanted == enabled then
        if wanted and changed then
            if restock then CloseRestock() else I.InvalidateAuctionRestockFamilies() end
        end
        return
    end
    enabled = wanted
    if not enabled then
        HideDock()
        if loader then loader:UnregisterEvent("ADDON_LOADED") end
    elseif host then
        RefreshLauncher()
    elseif _G.AuctionHouseFrame then
        AttachDock()
    else
        if not loader then
            loader = CreateFrame("Frame")
            loader:SetScript("OnEvent", function(_, _, name)
                if name == "Blizzard_AuctionHouseUI" then AttachDock() end
            end)
        end
        loader:RegisterEvent("ADDON_LOADED")
    end
end
