if EUI_CLIENT_BLOCKED then return end

local _, ns = ...
local I = ns._abrInternals
if not I or I.broken then return end
I.broken = true

local EABR = I.EABR
local KEY = "EABR_Restock"
local FOOD_DRINK = Enum.ItemConsumableSubclass.Fooddrink
local POTION = Enum.ItemConsumableSubclass.Potion
local AUCTION_HOUSE_AREAS = {
    1519, 1537, 1657, 1637, 1638, 1497, -- Faction capitals.
    976, 2255, 35, -- Gadgetzan, Everlook, Booty Bay.
}

local function IsInAuctionHouseArea()
    local zone = GetRealZoneText()
    local subzone = GetSubZoneText()
    local minimapZone = GetMinimapZoneText()
    for _, areaID in ipairs(AUCTION_HOUSE_AREAS) do
        local name = C_Map.GetAreaInfo(areaID)
        if name and name ~= "" and (zone == name or subzone == name or minimapZone == name) then
            return true
        end
    end
    return false
end
local bagSpace = { key = "bagSpace", minimum = "bagSpaceMinimum", texture = 133633,
    label = function() return EllesmereUI.L("Bag Space") end }
local junk = { key = "junk", texture = 133784, label = function() return EllesmereUI.L("Junk") end }
local wellFedFood = { key = "wellFedFood", groupMinimum = "wellFedFoodMinimum",
    texture = 136000, families = ns.RestockFoodTypes,
    label = function() return EllesmereUI.L("Well Fed Food") end }
local elixirs = { key = "elixirs", closest = "elixirsClosestLevel", texture = 134810,
    groupMinimum = "elixirsMinimum", label = function() return EllesmereUI.L("Elixirs") end }
local potions = { key = "potions", closest = "potionsClosestLevel", texture = 134712,
    groupMinimum = "potionsMinimum", label = function() return EllesmereUI.L("Potions") end }
local scrollsAndElixirs = {
    key = "scrollsAndElixirs", closest = "scrollsAndElixirsClosestLevel", texture = 134939,
    groupMinimum = "scrollsAndElixirsMinimum",
    label = function() return EllesmereUI.L("Scrolls and Elixirs") end,
}

function ns.BuildRestockStatFamilies(definitions, class)
    local families = {}
    for _, stat in ipairs(definitions) do
        local key = stat.setting:gsub("ConsumableByClass$", "")
        local classes = ns.FvConsumableStatClasses[key]
        if not class or not classes or classes[class] then
            local sources = { stat.items }
            if stat.health then sources[#sources + 1] = stat.health.items end
            families[#families + 1] = {
                key = key, label = stat.label, sources = sources, iconItemID = stat.scrollItemID,
            }
        end
    end
    return families
end

local playerClass = select(2, UnitClass("player")) or ""
local SCROLL_ELIXIR_TYPES = ns.BuildRestockStatFamilies(ns.FvStatConsumables, playerClass)
local ELIXIR_TYPES = ns.BuildRestockStatFamilies(ns.FvElixirConsumables, playerClass)
ns.RestockScrollElixirTypes, ns.RestockElixirTypes = SCROLL_ELIXIR_TYPES, ELIXIR_TYPES
local POTION_TYPES = {
    { key = "frenzy", label = "Frenzy", iconItemID = 250942, sources = { { 250938, 250939, 250940, 250941, 250942, 250943 } } },
    { key = "spellblasting", label = "Spellblasting", iconItemID = 250936, sources = { { 250932, 250933, 250934, 250935, 250936, 250937 } } },
    { key = "menders", label = "Mender's", iconItemID = 250948, sources = { { 250944, 250945, 250946, 250947, 250948, 250949 } } },
}
ns.RestockPotionTypes = POTION_TYPES
local weaponBuffs = {
    key = "weaponBuffs", groupMinimum = "weaponBuffsMinimum", texture = 134711,
    label = function() return EllesmereUI.L("Weapon Stones and Oils") end,
}
local damageOil = { key = "damageOil", label = EllesmereUI.L("Wizard / Damage Oil"),
    iconItemID = 20749, sources = {}, countUses = true }
local manaOil = { key = "manaOil", label = EllesmereUI.L("Mana Oil"),
    iconItemID = 20748, sources = {}, countUses = true }
local WEAPON_BUFF_TYPES = {
    damageOil,
    manaOil,
    { key = "weightstone", label = "Weightstone", iconItemID = 12643, sources = {} },
    { key = "sharpening", label = "Sharpening Stone", iconItemID = 18262, sources = {} },
}
local oilBottleUses = {}
if EABR.FOREVER then
    for _, buff in ipairs(EABR.FV_WEAPON_BUFFS) do
        local family
        if buff.key == "manaoil" then
            family = manaOil
        elseif buff.key:match("oil$") then
            family = damageOil
        elseif buff.key == "weightstone" then
            family = WEAPON_BUFF_TYPES[3]
        elseif buff.key == "sharpening" or buff.key == "elemental" or buff.key == "consecrated" then
            family = WEAPON_BUFF_TYPES[4]
        end
        if family then
            family.sources[#family.sources + 1] = buff.items
        end
        if buff.key == "wizardoil" or buff.key == "manaoil" then
            for _, itemID in ipairs(buff.items) do oilBottleUses[itemID] = 5 end
        end
    end
end
ns.RestockWeaponBuffTypes = WEAPON_BUFF_TYPES
elixirs.families, potions.families = ELIXIR_TYPES, POTION_TYPES
weaponBuffs.families = WEAPON_BUFF_TYPES
scrollsAndElixirs.families = SCROLL_ELIXIR_TYPES
local groups = { wellFedFood, scrollsAndElixirs, elixirs, potions, weaponBuffs }
local reagentGroups = {}
if EABR.FOREVER then
    local function RegisterReagents(key, label, reagents)
        if not reagents then return end
        local families = {}
        for _, reagent in ipairs(reagents) do
            local itemID, name = reagent[1], reagent[2]
            families[#families + 1] = { key = itemID, label = name, iconItemID = itemID }
        end
        local group = {
            key = key, groupMinimum = key .. "Minimum", texture = 134400,
            families = families, label = label, isClassReagent = true,
        }
        groups[#groups + 1] = group
        reagentGroups[#reagentGroups + 1] = group
        return families
    end

    -- Spell reagents stocked by reagent vendors.
    local vendorReagents = ({
        DRUID = {
            { 17021, "Wild Berries" }, { 17026, "Wild Thornroot" },
            { 17034, "Maple Seed" }, { 17035, "Stranglethorn Seed" }, { 17036, "Ashwood Seed" },
            { 17037, "Hornbeam Seed" }, { 17038, "Ironwood Seed" },
        },
        MAGE = { { 17020, "Arcane Powder" }, { 17031, "Rune of Teleportation" }, { 17032, "Rune of Portals" } },
        PALADIN = { { 17033, "Symbol of Divinity" }, { 21177, "Symbol of Kings" } },
        PRIEST = { { 17028, "Holy Candle" }, { 17029, "Sacred Candle" } },
        ROGUE = { { 5140, "Flash Powder" } },
        SHAMAN = { { 17030, "Ankh" } },
        WARLOCK = { { 5565, "Infernal Stone" }, { 16583, "Demonic Figurine" } },
    })[playerClass]
    local lightFeathers = { { 17056, "Light Feather" } }
    local auctionReagents = ({
        MAGE = lightFeathers,
        PRIEST = lightFeathers,
        SHAMAN = { { 17057, "Shiny Fish Scales" }, { 17058, "Fish Oil" } },
    })[playerClass]

    ns.RestockVendorReagentTypes = RegisterReagents("classReagents",
        function() return EllesmereUI.L("Vendor Reagents") end, vendorReagents)
    ns.RestockAuctionReagentTypes = RegisterReagents("auctionReagents",
        function() return EllesmereUI.L("Auction House Reagents") end, auctionReagents)
end
local healthPotion = { key = "healthPotion", minimum = "healthPotionMinimum", closest = "healthPotionClosestLevel", subclass = POTION,
      spell = EABR.FOREVER and 17534 or 1234768, otherSpell = 439,
      tiers = { 45, 35, 21, 12, 3 },
      iconItemID = EABR.FOREVER and 13446 or nil, texture = 134829, label = function() return EllesmereUI.L("Health Potions") end }
local manaPotion = { key = "manaPotion", minimum = "manaPotionMinimum", closest = "manaPotionClosestLevel", subclass = POTION,
      spell = EABR.FOREVER and 17531 or 1236648, otherSpell = 437,
      tiers = { 49, 41, 31, 22, 14, 5 },
      iconItemID = EABR.FOREVER and 13444 or nil, texture = 134850, label = function() return EllesmereUI.L("Mana Potions") end }
local reminders = {
    { key = "healthFood", minimum = "healthFoodMinimum", closest = "healthFoodClosestLevel", subclass = FOOD_DRINK,
      spell = EABR.FOREVER and 433 or 1290925, otherSpell = EABR.FOREVER and 1131 or nil,
      texture = 133995, label = function() return EllesmereUI.L("Health Food") end },
    { key = "manaDrink", minimum = "manaDrinkMinimum", closest = "manaDrinkClosestLevel", subclass = FOOD_DRINK,
      spell = EABR.FOREVER and 430 or 1290929, otherSpell = EABR.FOREVER and 1137 or 430,
      texture = 132794, label = function() return EllesmereUI.L("Mana Drink") end },
    healthPotion,
    manaPotion,
    wellFedFood,
    scrollsAndElixirs,
    elixirs,
    potions,
    weaponBuffs,
    bagSpace,
    junk,
}
for _, group in ipairs(reagentGroups) do reminders[#reminders + 1] = group end
local db, anchor, appliedPos, panelOpen
local countDirty, bagSpaceDirty, waitingForSpellText, watchItems, watchSupplies, watchLevel, playerLevel
local pendingItems, failedItems, spellRequests, descriptionKinds
local wasResting, sleepingBagRest, lastProfile
local styleDirty
local abrAnchor, appliedShared, appliedGrow
I.iconAnchorSetters[#I.iconAnchorSetters + 1] = function(v) abrAnchor = v end

I.restockWatching = false
I.dbSetters[#I.dbSetters + 1] = function(v) db = v end

function I.InvalidateRestockStyle()
    styleDirty = true
end

local function GetIconSize()
    local p = ns.GetRestockDisplay(db.profile)
    local size = math.floor(I.ICON_SIZE * (p.scale or 1) + 0.5)
    if p.iconShape and p.iconShape ~= "none" then
        return ns.IconDimensions(size, p)
    end
    return size, size
end

function ns.HasRestockGroupSelection(selection, families)
    if not next(selection) then return false end
    for _, family in ipairs(families) do
        if selection[family.key] == true then return true end
    end
    return false
end

local function IsReminderEnabled(reminder, restock)
    if reminder.families then
        return EABR.FOREVER and ns.HasRestockGroupSelection(restock[reminder.key], reminder.families)
    end
    return restock[reminder.key] == true
end

local function HasEnabledReagents(restock)
    for _, group in ipairs(reagentGroups) do
        if IsReminderEnabled(group, restock) then return true end
    end
    return false
end

local function GetAnchorSize(w, h)
    local p = db.profile
    local count = 0
    for _, reminder in ipairs(reminders) do
        if IsReminderEnabled(reminder, ns.GetRestockSettings(p)) then count = count + 1 end
    end
    count = math.max(count, 1)
    return count * w + (count - 1) * (ns.GetRestockDisplay(p).iconSpacing or 8), h
end

local function ApplyPosition()
    local settings = ns.GetRestockSettings(db.profile)
    local pos = db.profile.restockPos
    appliedPos = pos
    appliedShared = settings.useABRAnchor == true
    appliedGrow = ns.GetRestockDisplay(db.profile).growDirection or "CENTER"
    if appliedShared and abrAnchor then
        local point = appliedGrow == "LEFT" and "RIGHT" or (appliedGrow == "RIGHT" and "LEFT" or "CENTER")
        -- Follow the ABR mover without inheriting its rested-area visibility.
        anchor:ClearAllPoints()
        anchor:SetPoint(point, abrAnchor, point, 0, 0)
        return
    end
    if EllesmereUI.IsUnlockAnchored(KEY) and anchor:GetNumPoints() > 0 then return end
    anchor:ClearAllPoints()
    if pos then
        anchor:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    else
        anchor:SetPoint("CENTER", UIParent, "CENTER", 0, 130)
    end
end

local function RegisterUnlockElement()
    EllesmereUI:RegisterUnlockElements({
        EllesmereUI.MakeUnlockElement({
            key = KEY,
            label = "Restock",
            group = "AuraBuff Reminders",
            order = 601,
            noResize = true,
            noSizeMatchTarget = true,
            getFrame = function() return anchor end,
            getSize = function() return GetAnchorSize(GetIconSize()) end,
            isHidden = function()
                local restock = ns.GetRestockSettings(db.profile)
                if restock.enabled == false or restock.useABRAnchor then return true end
                return not (restock.healthFood or restock.manaDrink or restock.healthPotion or restock.manaPotion
                    or IsReminderEnabled(wellFedFood, restock)
                    or IsReminderEnabled(scrollsAndElixirs, restock) or IsReminderEnabled(elixirs, restock) or IsReminderEnabled(potions, restock)
                    or IsReminderEnabled(weaponBuffs, restock)
                    or HasEnabledReagents(restock)
                    or restock.bagSpace or restock.junk)
            end,
            savePos = function(_, point, relPoint, x, y)
                db.profile.restockPos = { point = point, relPoint = relPoint, x = x, y = y }
                if not EllesmereUI._unlockActive then ApplyPosition() end
            end,
            loadPos = function() return db.profile.restockPos end,
            clearPos = function() db.profile.restockPos = nil end,
            applyPos = ApplyPosition,
        }),
    }, "EllesmereUIAuraBuffReminders")
end

local function GetSupplyDescription(spellID)
    if not spellID then return end
    local description = C_Spell.GetSpellDescription(spellID)
    if issecretvalue(description) then return end
    if description and description ~= "" then
        spellRequests[spellID] = nil
        -- Ignore rank values, but preserve the entire effect text, including any buff or mana clause.
        return (description:gsub("%d[%d.,]*%d", "0"):gsub("%d", "0"):gsub("%s+", " "))
    end
    if spellRequests[spellID] == nil then
        spellRequests[spellID] = true
        C_Spell.RequestLoadSpellData(spellID)
    end
    if spellRequests[spellID] then waitingForSpellText = true end
end

local function RequestItemData(id)
    if not pendingItems[id] and not failedItems[id] then
        pendingItems[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
end

local function AddInventoryCount(reminder, id, count)
    local items = reminder.items
    items[id] = (items[id] or 0) + count
end

local function CountJunkSlot(info, id)
    if info.hasNoValue then return end
    local quality, hasNoValue = info.quality, info.hasNoValue
    if quality == nil or (quality == Enum.ItemQuality.Poor and hasNoValue == nil) then
        if not C_Item.IsItemDataCachedByID(id) then
            junk.incomplete = true
            RequestItemData(id)
            return
        end
        local _, _, itemQuality, _, _, _, _, _, _, _, sellPrice = C_Item.GetItemInfo(id)
        quality, hasNoValue = itemQuality, not sellPrice or sellPrice <= 0
        if quality == nil then junk.incomplete = true end
    end
    if quality == Enum.ItemQuality.Poor and not hasNoValue then
        junk.count = junk.count + 1
        AddInventoryCount(junk, id, info.stackCount)
    end
end

local function UsesClosestLevel(reminder, restock)
    return reminder == wellFedFood or (reminder.closest ~= nil and restock[reminder.closest] ~= false)
end

local function FavoriteFood(restock, family)
    local favorite = restock.wellFedFoodFavorites and restock.wellFedFoodFavorites[family.key]
    if favorite then
        for _, source in ipairs(family.sources) do
            if tContains(source, favorite) then return favorite end
        end
    end
end

local function PrepareEligibleItems(sources, closest, level, eligible, tracked, onMissing, pickItem, tier, favorite)
    wipe(eligible)
    if favorite then
        local required = select(5, C_Item.GetItemInfo(favorite))
        if required == nil then
            if onMissing(favorite) then return false, true end
        elseif required <= (level or UnitLevel("player")) then
            eligible[favorite] = true
            if tracked then tracked[favorite] = true end
            return true, false, favorite, true
        end
    end
    local bestLevel = closest and -1 or 0
    local preferredID, preferredLevel
    local incomplete = false
    for _, source in ipairs(sources) do
        for _, item in ipairs(source) do
            local id = type(item) == "table" and item[1] or item
            if tracked then tracked[id] = true end
            local required = 0
            if level then required = select(5, C_Item.GetItemInfo(id)) end
            if required == nil then
                if onMissing(id) then incomplete = true end
            elseif not level or required <= level then
                if pickItem and (not preferredLevel or required > preferredLevel) then
                    preferredID, preferredLevel = id, required
                    if tier then wipe(tier) end
                end
                if tier and required == preferredLevel then tier[#tier + 1] = id end
                if closest and required > bestLevel then
                    wipe(eligible)
                    bestLevel = required
                end
                if not closest or bestLevel == required then eligible[id] = true end
            end
        end
    end
    return bestLevel >= 0, incomplete, preferredID
end

local function RequestTierItem(id)
    RequestItemData(id)
    return not failedItems[id]
end

function I.CountAuctionRestockStock(eligible, limit)
    local count = 0
    for id in pairs(eligible) do
        count = count + C_Item.GetItemCount(id, false, oilBottleUses[id] ~= nil)
        if limit and count >= limit then break end
    end
    return count
end

local function PrepareGroupCount(group)
    wipe(group.trackedItems)
    group.count = 0
    if group.countedUses then wipe(group.countedUses) end
    if group.isClassReagent then
        -- The item count also covers the equipped reagent bag.
        for _, family in ipairs(group.families) do
            if family.enabled then
                local id = family.key
                local count = C_Item.GetItemCount(id, false, false, false, false)
                family.count, family.usable = count, true
                group.count = group.count + count
                if count > 0 then group.items[id] = count end
            end
        end
        return
    end
    for _, family in ipairs(group.families) do
        if family.enabled then
            family.eligibleItems = family.eligibleItems or {}
            family.count = 0
            family.usable, family.incomplete = PrepareEligibleItems(family.sources,
                group.closestLevel, group.closestLevel and playerLevel,
                family.eligibleItems, group.trackedItems, RequestTierItem, nil, nil, family.favorite)
            if family.countUses and not family.incomplete then
                family.count = I.CountAuctionRestockStock(family.eligibleItems)
                group.count = group.count + family.count
                if not group.countedUses then group.countedUses = {} end
                for id in pairs(family.eligibleItems) do group.countedUses[id] = true end
            end
        end
    end
end

local auctionPotionSources = {}
local auctionReminders = { wellFedFood, scrollsAndElixirs, elixirs, healthPotion, manaPotion, potions, weaponBuffs }
local function VisitAuctionFamilies(restock, visit)
    for _, reminder in ipairs(auctionReminders) do
        if reminder.families and IsReminderEnabled(reminder, restock) then
            for _, family in ipairs(reminder.families) do
                if restock[reminder.key][family.key] == true then
                    local key, label, itemID, count, minimum, need = visit(reminder.key .. ":" .. family.key,
                        EllesmereUI.L(family.label), family.sources,
                        UsesClosestLevel(reminder, restock), restock[reminder.groupMinimum],
                        reminder == wellFedFood, reminder, reminder == wellFedFood and FavoriteFood(restock, family))
                    if key then return key, label, itemID, count, minimum, need end
                end
            end
        elseif restock[reminder.key] == true then
            local items = reminder.key == "healthPotion" and EllesmereUI.FOREVER_HEALING_POTIONS
                or reminder.key == "manaPotion" and EllesmereUI.FOREVER_MANA_POTIONS
            if items then
                local sources = auctionPotionSources[items]
                if not sources then
                    sources = { items }
                    auctionPotionSources[items] = sources
                end
                local key, label, itemID, count, minimum, need = visit(reminder.key, reminder.label(), sources,
                    UsesClosestLevel(reminder, restock), restock[reminder.minimum], false, potions)
                if key then return key, label, itemID, count, minimum, need end
            end
        end
    end
end

local function RequestAuctionItem(requested, id)
    if requested[id] == nil then
        requested[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
    return requested[id] == true
end

function I.FindAuctionRestockShortage(restock, searched, requested, onlyKey, visit)
    local level = UnitLevel("player")
    local loading = false
    local eligible = {}
    local function RequestMissing(id)
        return RequestAuctionItem(requested, id)
    end
    local function Shortage(key, label, sources, closest, minimum, compareFood, _, favorite)
        if searched[key] or (onlyKey and key ~= onlyKey) then return end
        local tier = compareFood and visit and {}
        local _, incomplete, itemID = PrepareEligibleItems(sources, closest, level, eligible, nil, RequestMissing, true, tier, favorite)
        if incomplete then loading = true end
        if incomplete or not itemID then return end
        local count = I.CountAuctionRestockStock(eligible, minimum)
        if count >= minimum then return end
        -- The minimum is in applications, but the Auction House sells whole bottles.
        local need = math.ceil((minimum - count) / (oilBottleUses[itemID] or 1))
        if visit then
            local candidates
            if tier and #tier > 1 then
                -- A shared food use spell guarantees the same Well Fed effect and duration.
                local _, spellID = C_Item.GetItemSpell(itemID)
                if spellID then
                    for i = 2, #tier do
                        local id = tier[i]
                        local _, candidateSpell = C_Item.GetItemSpell(id)
                        if candidateSpell == spellID then
                            candidates = candidates or { itemID }
                            candidates[#candidates + 1] = id
                        end
                    end
                end
            end
            visit(key, label, itemID, need, candidates, oilBottleUses[itemID] ~= nil)
            return
        end
        return key, label, itemID, count, minimum, need
    end

    local key, label, itemID, count, minimum, need = VisitAuctionFamilies(restock, Shortage)
    if key then return key, label, itemID, count, minimum, need end
    return nil, loading
end

function I.VisitAuctionRestockDefaults(restock, requested, level, visit)
    local function RequestMissing(id)
        return RequestAuctionItem(requested, id)
    end
    VisitAuctionFamilies(restock, function(key, label, sources, closest, minimum, _, section, favorite)
        local eligible = {}
        local _, loading, itemID, preferred = PrepareEligibleItems(sources, closest, level, eligible,
            nil, RequestMissing, true, nil, favorite)
        visit(section.key, section.label(), section.texture, key, label, sources, itemID, loading,
            not loading and eligible or nil, minimum, preferred)
    end)
end

local function UpdateGroupShortages(group, minimum)
    wipe(group.lines)
    group.lines[1] = group.label()
    local firstSelected
    for _, family in ipairs(group.families) do
        if family.enabled then
            firstSelected = firstSelected or family
            if family.usable and not family.incomplete and family.count < minimum then
                group.lines[#group.lines + 1] = EllesmereUI.Lf("%1$s (%2$d/%3$d)", EllesmereUI.L(family.label), family.count, minimum)
            end
        end
    end
    group.iconItemID = firstSelected and firstSelected.iconItemID
    group.hasShortage = #group.lines > 1
    group.tooltip = table.concat(group.lines, "\n")
    group.badgeDirty = true
    group.lastMinimum = minimum
end

local function GetMinimumTier(reminder)
    if not reminder.closestLevel or not EABR.FOREVER then return 0 end
    -- Keep the current tier as the minimum even when its bags are empty.
    if reminder.tiers then
        for _, level in ipairs(reminder.tiers) do
            if playerLevel >= level then return level end
        end
    elseif playerLevel >= 5 then
        return math.min(55, 5 + 10 * math.floor((playerLevel - 5) / 10))
    end
    return 0
end

local function CountBagItems()
    waitingForSpellText = false
    wipe(descriptionKinds)
    local countFood, countPotions = false, false
    local manaDrink
    for _, reminder in ipairs(reminders) do
        if reminder.items then wipe(reminder.items) end
        if reminder.enabled and reminder ~= bagSpace and not reminder.items then reminder.items = {} end
        if reminder.key == "manaDrink" and reminder.enabled then manaDrink = reminder end
        if reminder.spell and reminder.enabled then
            -- Reference spells supply the localized wording for the whole effect.
            local plain = GetSupplyDescription(reminder.spell)
            local second = GetSupplyDescription(reminder.otherSpell)
            if plain then descriptionKinds[plain] = reminder end
            if second then descriptionKinds[second] = reminder end
            local hasReference = plain ~= nil or second ~= nil
            if hasReference then
                if reminder.subclass == POTION then countPotions = true else countFood = true end
            end
            reminder.count, reminder.incomplete, reminder.bestLevel = 0, not hasReference, GetMinimumTier(reminder)
            reminder.badgeDirty = true
        end
    end
    local countSupplies = countFood or countPotions
    local countGroups = wellFedFood.enabled or scrollsAndElixirs.enabled or elixirs.enabled or potions.enabled or weaponBuffs.enabled
    for _, group in ipairs(groups) do
        if group.enabled then PrepareGroupCount(group) end
    end
    if junk.enabled then
        junk.count, junk.incomplete, junk.badgeDirty = 0, false, true
    elseif not countSupplies and not countGroups then
        return
    end

    local incompleteFood, incompletePotions = false, false
    for bag = 0, NUM_BAG_SLOTS do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id and junk.enabled then CountJunkSlot(info, id) end
            if id and countGroups then
                for _, group in ipairs(groups) do
                    if group.enabled and group.trackedItems[id] then
                        for _, family in ipairs(group.families) do
                            if family.enabled and not family.countUses and family.eligibleItems[id] then
                                family.count = family.count + info.stackCount
                            end
                        end
                        AddInventoryCount(group, id, info.stackCount)
                        if not (group.countedUses and group.countedUses[id]) then
                            group.count = group.count + info.stackCount
                        end
                    end
                end
            end
            if id and countSupplies then
                local class, subclass = select(6, C_Item.GetItemInfoInstant(id))
                local matchDescription = (countFood and subclass == FOOD_DRINK) or (countPotions and subclass == POTION)
                if class == Enum.ItemClass.Consumable and matchDescription then
                    local unresolved = false
                    if not C_Item.IsItemDataCachedByID(id) then
                        unresolved = true
                        RequestItemData(id)
                    else
                        local _, spellID = C_Item.GetItemSpell(id)
                        local description = GetSupplyDescription(spellID)
                        local reminder = description and descriptionKinds[description]
                        if EABR.FOREVER and id == 13724 and manaDrink then reminder = manaDrink end
                        if reminder and reminder.subclass == subclass then
                            AddInventoryCount(reminder, id, info.stackCount)
                            local requiredLevel = 0
                            if reminder.closestLevel then requiredLevel = select(5, C_Item.GetItemInfo(id)) end
                            if not requiredLevel then
                                reminder.incomplete = true
                            elseif requiredLevel >= reminder.bestLevel
                                and (not reminder.closestLevel or requiredLevel <= playerLevel) then
                                if requiredLevel > reminder.bestLevel then
                                    reminder.bestLevel, reminder.count = requiredLevel, 0
                                end
                                reminder.count = reminder.count + info.stackCount
                            end
                        elseif spellID and not description then
                            unresolved = true
                        end
                    end
                    if unresolved then
                        if subclass == POTION then incompletePotions = true else incompleteFood = true end
                    end
                end
            end
        end
    end
    if incompleteFood or incompletePotions then
        for _, reminder in ipairs(reminders) do
            if reminder.enabled and ((incompleteFood and reminder.subclass == FOOD_DRINK)
                or (incompletePotions and reminder.subclass == POTION)) then
                reminder.incomplete = true
            end
        end
    end
end

local function CountFreeSlots()
    local free = 0
    for bag = 0, NUM_BAG_SLOTS do
        local slots, family = C_Container.GetContainerNumFreeSlots(bag)
        if not family or family == 0 then free = free + (slots or 0) end
    end
    if bagSpace.count ~= free then
        bagSpace.count = free
        bagSpace.badgeDirty = true
    end
end

local function HideIcons()
    for _, reminder in ipairs(reminders) do
        local icon = reminder.icon
        if icon and icon:IsShown() then icon:Hide() end
    end
end

I.panelOpenSetters[#I.panelOpenSetters + 1] = function(open)
    panelOpen = open
    if open and I.restockWatching then HideIcons() end
end

local function RetryFailedData()
    if not watchItems then return end
    wipe(failedItems)
    for spellID, pending in pairs(spellRequests) do
        if pending == false then spellRequests[spellID] = nil end
    end
end

local function OnEvent(_, event, id, success)
    if event == "SPELL_UPDATE_COOLDOWN" then
        -- Forever reports the hidden tracking aura through this event.
        if not sleepingBagRest and not I.isSecret(id) and id == EABR.SLEEPING_BAG_TRACKING and IsResting() then
            sleepingBagRest = true
            HideIcons()
        end
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        sleepingBagRest = nil
        countDirty, bagSpaceDirty = true, true
        return
    elseif event == "PLAYER_UPDATE_RESTING" then
        if not IsResting() then sleepingBagRest = nil end
        -- Forever's main ABR frame already requests a refresh on this event.
        if not EABR.FOREVER then I.RequestRefresh() end
        return
    elseif event == "ITEM_DATA_LOAD_RESULT" then
        if not pendingItems[id] then return end
        pendingItems[id] = nil
        if not success then failedItems[id] = true end
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        if not spellRequests[id] then return end
        if not success then spellRequests[id] = false end
    elseif event == "SPELL_TEXT_UPDATE" then
        if not waitingForSpellText then return end
    elseif event == "PLAYER_LEVEL_UP" then
        playerLevel = id
    elseif event == "BAG_UPDATE_DELAYED" then
        bagSpaceDirty = true
        RetryFailedData()
    end
    countDirty = true
    I.RequestRefresh()
end

local function RestockTooltip(icon)
    local reminder = icon._restockReminder
    local heading = reminder.tooltip or reminder.text
    local items = reminder.items
    if not items then return heading end

    local lines = {}
    for id, count in pairs(items) do
        local name = C_Item.GetItemInfo(id)
        if not name then name = EllesmereUI.Lf("Item #%1$d", id) end
        lines[#lines + 1] = EllesmereUI.Lf("%1$s x%2$d", name, count)
    end
    table.sort(lines)
    if #lines == 0 then lines[1] = EllesmereUI.L("None") end
    return heading .. "\n\n" .. EllesmereUI.L("In Your Bags") .. "\n" .. table.concat(lines, "\n")
end

local function RenderReminder(reminder, p, w, h, x)
    local icon = reminder.icon
    if not icon then
        reminder.text = reminder.label()
        icon = I.BuildVisualIcon(nil, anchor, ns.GetRestockDisplay)
        reminder.icon = icon
        icon:SetMouseClickEnabled(false)
        icon._restockReminder = reminder
        icon._eabrShowTooltips = function()
            return ns.GetRestockSettings(db.profile).showTooltips ~= false
        end
        EABR.SetIconHighlight(icon, false)
        EABR.ApplyIconTooltipData(icon, { label = RestockTooltip })
    end
    if reminder.x ~= x then
        reminder.x = x
        icon:ClearAllPoints()
        icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
    end
    if styleDirty or not icon:IsShown() then
        icon:SetSize(w, h)
        icon:SetFrameStrata(p.frameStrata or "MEDIUM")
        icon:SetAlpha(p.opacity or 1)
        I.SetVisualIconText(icon, reminder.text)
        EABR.ApplyIconBorder(icon, false)
        I.ApplyGlow(icon, p)
        reminder.badgeDirty = true
    end
    if reminder.badgeDirty then
        local itemID = reminder.iconItemID
        if itemID and itemID ~= reminder.resolvedIconItemID then
            local itemTexture = C_Item.GetItemIconByID(itemID)
            if itemTexture then
                reminder.resolvedIconItemID = itemID
                reminder.resolvedItemTexture = itemTexture
            end
        end
        local texture = (itemID and itemID == reminder.resolvedIconItemID and reminder.resolvedItemTexture)
            or (reminder.subclass == FOOD_DRINK and I.Tex(reminder.spell)) or reminder.texture
        if texture ~= reminder.iconTexture then
            reminder.iconTexture = texture
            icon._icon:SetTexture(texture)
            if reminder == junk then icon._icon:SetDesaturated(true) end
        end
        local count, incomplete = reminder.count, reminder.incomplete
        local badge
        if reminder == bagSpace or reminder == junk then
            badge = incomplete and (count .. "+") or tostring(count)
        elseif incomplete and p.showCount ~= false then
            badge = count > 0 and (count .. "+") or "?"
        end
        EABR.ApplyIconBagCount(icon, count, not incomplete and count == 0, nil, badge)
        reminder.badgeDirty = false
    end
    if not icon:IsShown() then icon:Show() end
end

function I.RefreshRestock()
    local profile = db.profile
    local restock = ns.GetRestockSettings(profile)
    local wantSupplies = restock.healthFood or restock.manaDrink or restock.healthPotion or restock.manaPotion
    local wantGroups = IsReminderEnabled(wellFedFood, restock) or IsReminderEnabled(scrollsAndElixirs, restock)
        or IsReminderEnabled(elixirs, restock) or IsReminderEnabled(potions, restock) or IsReminderEnabled(weaponBuffs, restock)
        or HasEnabledReagents(restock)
    local wantItems = wantSupplies or restock.junk or wantGroups
    if restock.enabled == false or not (wantItems or restock.bagSpace) then
        if I.restockWatching then
            anchor:UnregisterAllEvents()
            HideIcons()
            I.restockWatching = false
            countDirty, bagSpaceDirty, waitingForSpellText = true, true, nil
            watchItems, watchSupplies, watchLevel, playerLevel = nil, nil, nil, nil
            wasResting, sleepingBagRest, lastProfile = nil, nil, nil
            wipe(pendingItems)
            wipe(failedItems)
            wipe(spellRequests)
        end
        return
    end

    local w, h = GetIconSize()
    local anchorWidth = GetAnchorSize(w, h)
    if not anchor then
        pendingItems, failedItems, spellRequests, descriptionKinds = {}, {}, {}, {}
        anchor = CreateFrame("Frame", "EABR_RestockAnchor", UIParent)
        anchor:SetSize(anchorWidth, h)
        anchor:SetScript("OnEvent", OnEvent)
        ApplyPosition()
        RegisterUnlockElement()
        if not restock.useABRAnchor and EllesmereUI.IsUnlockAnchored(KEY) then
            EllesmereUI.ReapplyOwnAnchor(KEY)
        end
    else
        local shared = restock.useABRAnchor == true
        local grow = ns.GetRestockDisplay(profile).growDirection or "CENTER"
        if shared ~= appliedShared then
            anchor:ClearAllPoints()
            ApplyPosition()
            if not shared and EllesmereUI.IsUnlockAnchored(KEY) then EllesmereUI.ReapplyOwnAnchor(KEY) end
        elseif shared and appliedGrow ~= grow then
            ApplyPosition()
        elseif not shared and not EllesmereUI._unlockActive and appliedPos ~= profile.restockPos then
            ApplyPosition()
        end
    end
    if not I.restockWatching then
        I.restockWatching = true
        anchor:RegisterEvent("BAG_UPDATE_DELAYED")
        anchor:RegisterEvent("PLAYER_UPDATE_RESTING")
        anchor:RegisterEvent("PLAYER_ENTERING_WORLD")
        if EABR.FOREVER then
            anchor:RegisterEvent("ZONE_CHANGED_NEW_AREA")
            anchor:RegisterEvent("ZONE_CHANGED")
            anchor:RegisterEvent("ZONE_CHANGED_INDOORS")
        end
        if EABR.FOREVER then
            anchor:RegisterEvent("SPELL_UPDATE_COOLDOWN")
        end
    end
    if wantItems and not watchItems then
        watchItems = true
        anchor:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    elseif watchItems and not wantItems then
        watchItems = nil
        anchor:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
        wipe(pendingItems)
        wipe(failedItems)
    end
    if wantSupplies and not watchSupplies then
        watchSupplies = true
        anchor:RegisterEvent("SPELL_DATA_LOAD_RESULT")
        anchor:RegisterEvent("SPELL_TEXT_UPDATE")
    elseif watchSupplies and not wantSupplies then
        watchSupplies, waitingForSpellText = nil, nil
        anchor:UnregisterEvent("SPELL_DATA_LOAD_RESULT")
        anchor:UnregisterEvent("SPELL_TEXT_UPDATE")
        wipe(spellRequests)
    end

    if profile ~= lastProfile then
        lastProfile = profile
        styleDirty = true
        countDirty = true
    end
    if anchor:GetWidth() ~= anchorWidth or anchor:GetHeight() ~= h then
        anchor:SetSize(anchorWidth, h)
        styleDirty = true
    end
    local auctionAreaRequired = EABR.FOREVER and restock.auctionSuppliesCapitalOnly ~= false
    local auctionSuppliesAllowed = not auctionAreaRequired or IsInAuctionHouseArea()
    local wantLevel = false
    for _, reminder in ipairs(reminders) do
        local enabled = IsReminderEnabled(reminder, restock)
        if (reminder.families and reminder.key ~= "classReagents") or reminder.subclass == POTION then
            enabled = enabled and auctionSuppliesAllowed
        end
        local closest = enabled and UsesClosestLevel(reminder, restock)
        if enabled ~= reminder.enabled or closest ~= reminder.closestLevel then
            reminder.enabled, reminder.closestLevel = enabled, closest
            if reminder == bagSpace then
                bagSpaceDirty = true
            else
                countDirty = true
            end
        end
        if closest then wantLevel = true end
    end
    for _, group in ipairs(groups) do
        if group.enabled then
            if not group.trackedItems then group.trackedItems, group.lines = {}, {} end
            for _, family in ipairs(group.families) do
                local enabled = restock[group.key][family.key] == true
                local favorite = enabled and group == wellFedFood and FavoriteFood(restock, family) or nil
                if enabled ~= family.enabled or favorite ~= family.favorite then
                    family.enabled, family.favorite = enabled, favorite
                    countDirty = true
                end
                if favorite then wantLevel = true end
            end
        end
    end
    if wantLevel ~= watchLevel then
        watchLevel = wantLevel
        if wantLevel then
            playerLevel = UnitLevel("player")
            anchor:RegisterEvent("PLAYER_LEVEL_UP")
        else
            anchor:UnregisterEvent("PLAYER_LEVEL_UP")
        end
    end
    local resting = IsResting()
    if not resting or sleepingBagRest then
        wasResting = false
        HideIcons()
        return
    end
    if wasResting == false then
        RetryFailedData()
        countDirty = true
    end
    wasResting = true
    if panelOpen then return end
    local recounted = countDirty
    if recounted then
        countDirty = false
        if watchItems then CountBagItems() end
    end
    for _, group in ipairs(groups) do
        if group.enabled then
            local minimum = restock[group.groupMinimum]
            if recounted or group.lastMinimum ~= minimum then UpdateGroupShortages(group, minimum) end
        end
    end
    if bagSpaceDirty and bagSpace.enabled then
        CountFreeSlots()
        bagSpaceDirty = false
    end
    local visible = 0
    for _, reminder in ipairs(reminders) do
        local minimum = reminder.minimum
        reminder.visible = reminder.enabled and ((minimum and reminder.count < restock[minimum])
            or reminder.hasShortage
            or (reminder == junk and reminder.count > 0))
        if reminder.visible then
            visible = visible + 1
        elseif reminder.icon and reminder.icon:IsShown() then
            reminder.icon:Hide()
        end
    end
    if visible == 0 then return end
    local p = ns.GetRestockDisplay(profile)
    local step = w + (p.iconSpacing or 8)
    local x = -(visible - 1) * step / 2
    if p.growDirection == "LEFT" then
        x = (anchor:GetWidth() - w) / 2
        step = -step
    elseif p.growDirection == "RIGHT" then
        x = -(anchor:GetWidth() - w) / 2
    end
    for _, reminder in ipairs(reminders) do
        if reminder.visible then
            RenderReminder(reminder, p, w, h, x)
            x = x + step
        end
    end
    styleDirty = false
end

I.broken = false
