local _, ns = ...

local scanner = CreateFrame("Frame")

-- Complete coverage of all WoW item classes & subclasses so no single query hits server row caps
local SCAN_STEPS = {
    -- 1. Trade Goods (herbs, ores, bars, cloth, leather, enchanting mats, meat, parts, elementals)
    { name = "Trade Goods", filters = { { classID = 7 } } },
    -- 2. Consumables (potions, elixirs, flasks, food, drink, bandages, scrolls)
    { name = "Consumables", filters = { { classID = 0 } } },
    -- 3. Recipes (plans, patterns, formulas, schematics, books)
    { name = "Recipes", filters = { { classID = 9 } } },
    -- 4. Bags, Quivers, Projectiles, Reagents, Gems, Tradeable Quest Items, Miscellaneous
    {
        name = "Bags & Misc",
        filters = {
            { classID = 1 },
            { classID = 11 },
            { classID = 6 },
            { classID = 5 },
            { classID = 3 },
            { classID = 12 },
            { classID = 15 },
        },
    },
    -- 5. Armor: Jewelry, Trinkets, Cloaks/Misc & Cloth
    {
        name = "Cloth & Jewelry",
        filters = {
            { classID = 4, subClassID = 0 },
            { classID = 4, subClassID = 1 },
            { classID = 4, subClassID = 5 },
        },
    },
    -- 6. Armor: Leather
    { name = "Leather", filters = { { classID = 4, subClassID = 2 } } },
    -- 7. Armor: Mail
    { name = "Mail", filters = { { classID = 4, subClassID = 3 } } },
    -- 8. Armor: Plate, Shields & Relics
    {
        name = "Plate & Shields",
        filters = {
            { classID = 4, subClassID = 4 },
            { classID = 4, subClassID = 6 },
            { classID = 4, subClassID = 7 },
            { classID = 4, subClassID = 8 },
            { classID = 4, subClassID = 9 },
            { classID = 4, subClassID = 10 },
            { classID = 4, subClassID = 11 },
        },
    },
    -- 9. Weapons: Swords, Daggers, Staves & Fist Weapons
    {
        name = "Weapons I",
        filters = {
            { classID = 2, subClassID = 7 },
            { classID = 2, subClassID = 8 },
            { classID = 2, subClassID = 10 },
            { classID = 2, subClassID = 13 },
            { classID = 2, subClassID = 15 },
        },
    },
    -- 10. Weapons: Axes, Maces, Polearms, Ranged, Wands & Misc
    {
        name = "Weapons II",
        filters = {
            { classID = 2, subClassID = 0 },
            { classID = 2, subClassID = 1 },
            { classID = 2, subClassID = 2 },
            { classID = 2, subClassID = 3 },
            { classID = 2, subClassID = 4 },
            { classID = 2, subClassID = 5 },
            { classID = 2, subClassID = 6 },
            { classID = 2, subClassID = 9 },
            { classID = 2, subClassID = 11 },
            { classID = 2, subClassID = 12 },
            { classID = 2, subClassID = 14 },
            { classID = 2, subClassID = 16 },
            { classID = 2, subClassID = 17 },
            { classID = 2, subClassID = 18 },
            { classID = 2, subClassID = 19 },
            { classID = 2, subClassID = 20 },
        },
    },
}

local isAutoPaging = false
local isFullCategoryScan = false
local fullScanStep = 0
local pendingStepQuery = false
local awaitingBatch = false
local lastRequestAt = 0
local processedBrowseCount = 0
local syncedCount = 0
local seenItems = {}

local scanButton = nil
local statusLabel = nil
local hideStatusTimer = nil
local scanTicker = nil

local function UpdateUIState(statusText, autoFadeSeconds)
    if scanButton then
        if isFullCategoryScan then
            scanButton:SetText(string.format("Stop (%d/%d)", fullScanStep, #SCAN_STEPS))
        else
            scanButton:SetText("Scan All")
        end
    end

    if not statusLabel then
        return
    end

    if hideStatusTimer then
        hideStatusTimer:Cancel()
        hideStatusTimer = nil
    end

    if statusText ~= nil then
        statusLabel:SetText(statusText)
    end

    if autoFadeSeconds and statusText and statusText ~= "" and C_Timer and C_Timer.NewTimer then
        hideStatusTimer = C_Timer.NewTimer(autoFadeSeconds, function()
            if statusLabel and not isAutoPaging and not isFullCategoryScan then
                statusLabel:SetText("")
            end
            hideStatusTimer = nil
        end)
    end
end

local function GetTopHeaderLevel(frame)
    local level = (frame:GetFrameLevel() or 1) + 550
    for _, child in ipairs({ frame.CloseButton, frame.NineSlice, frame.TitleContainer }) do
        if child and child.GetFrameLevel then
            local childLevel = child:GetFrameLevel() or 0
            if childLevel + 10 > level then
                level = childLevel + 10
            end
        end
    end
    return level
end

local function ConfigureScanButton()
    if not scanButton or scanButton._apConfigured then
        return
    end
    scanButton._apConfigured = true

    scanButton:SetScript("OnClick", function()
        if isFullCategoryScan or isAutoPaging then
            StopAllScanning(false)
        else
            ns.StartFullCategoryScan()
        end
    end)

    scanButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Scan All Auction Prices", 1, 1, 1)
        GameTooltip:AddLine("Scan all categories and cache the lowest prices across the entire Auction House.", 0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)

    scanButton:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

local function EnsureAuctionControls()
    local ahFrame = _G["AuctionHouseFrame"]
    if not ahFrame then
        return false
    end

    local targetLevel = GetTopHeaderLevel(ahFrame)

    if not scanButton then
        scanButton = CreateFrame("Button", "AuctionPriceScanAllButton", ahFrame, "UIPanelButtonTemplate")
        scanButton:SetSize(92, 20)
        if ahFrame.CloseButton then
            scanButton:SetFrameStrata(ahFrame.CloseButton:GetFrameStrata())
            scanButton:SetPoint("RIGHT", ahFrame.CloseButton, "LEFT", -6, 0)
        else
            scanButton:SetFrameStrata("HIGH")
            scanButton:SetPoint("TOPRIGHT", ahFrame, "TOPRIGHT", -32, -2)
        end
        scanButton:SetText("Scan All")
        scanButton:Show()
    end

    scanButton:SetFrameLevel(targetLevel)

    if not statusLabel then
        -- Parent to scanButton so it shares the same high FrameLevel above NineSlice/TitleContainer
        statusLabel = scanButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        statusLabel:SetPoint("RIGHT", scanButton, "LEFT", -8, 0)
        statusLabel:SetTextColor(0.9, 0.9, 0.9, 1)
        statusLabel:SetText("")
    end

    return true
end

local function IsBrowseViewActive()
    if not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then
        return false
    end
    if AuctionHouseFrame.BrowseResultsFrame and not AuctionHouseFrame.BrowseResultsFrame:IsShown() then
        return false
    end
    return true
end

local function StopTicker()
    if scanTicker then
        scanTicker:Cancel()
        scanTicker = nil
    end
end

local function StopAllScanning(completed)
    local wasFull = isFullCategoryScan
    local wasPaging = isAutoPaging

    isAutoPaging = false
    isFullCategoryScan = false
    fullScanStep = 0
    pendingStepQuery = false
    awaitingBatch = false
    StopTicker()

    if completed then
        if AuctionPriceDB then
            AuctionPriceDB.lastScan = time()
        end
        if syncedCount > 0 then
            UpdateUIState(string.format("|cff33ff99Synced: %d|r", syncedCount), 6)
        else
            UpdateUIState("", nil)
        end
        if wasFull then
            ns.Print(string.format("Full scan complete! Updated %d items (total cached: %d).", syncedCount, ns.CountKnownItems()))
        end
    elseif wasFull or wasPaging then
        UpdateUIState("", nil)
        if wasFull then
            ns.Print(string.format("Scan stopped (%d items updated).", syncedCount))
        end
    else
        UpdateUIState(nil, nil)
    end
end

local function RecordBrowseEntry(entry)
    if not entry or not entry.itemKey then
        return
    end

    local itemID = entry.itemKey.itemID
    local minPrice = entry.minPrice
    if not itemID or not minPrice or minPrice <= 0 then
        return
    end

    if not seenItems[itemID] then
        seenItems[itemID] = true
        ns.SetUnitPrice(itemID, minPrice, false)
        syncedCount = syncedCount + 1
    else
        ns.SetUnitPrice(itemID, minPrice, true)
    end
end

local function ProcessBrowseResults(resetPageOffset)
    if not C_AuctionHouse or not C_AuctionHouse.GetBrowseResults then
        return
    end

    local results = C_AuctionHouse.GetBrowseResults()
    if not results then
        return
    end

    if resetPageOffset then
        processedBrowseCount = 0
        if not isFullCategoryScan then
            syncedCount = 0
            wipe(seenItems)
        end
    end

    local total = #results
    for i = processedBrowseCount + 1, total do
        RecordBrowseEntry(results[i])
    end
    processedBrowseCount = total
end

local function TrySendCurrentStepQuery()
    if not isFullCategoryScan or not pendingStepQuery then
        return false
    end

    if not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then
        StopAllScanning(false)
        return false
    end

    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        return false
    end

    local step = SCAN_STEPS[fullScanStep]
    if not step then
        StopAllScanning(true)
        return false
    end

    pendingStepQuery = false
    awaitingBatch = true
    lastRequestAt = GetTime and GetTime() or 0

    UpdateUIState(string.format("%s (%d items)", step.name, syncedCount), nil)

    local sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
    C_AuctionHouse.SendBrowseQuery({
        searchString = "",
        sorts = { { sortOrder = sortOrder, reverseSort = false } },
        filters = {},
        itemClassFilters = step.filters,
    })
    return true
end

local function StepTick()
    if isFullCategoryScan and pendingStepQuery then
        TrySendCurrentStepQuery()
        return
    end

    if not isAutoPaging then
        return
    end

    if not IsBrowseViewActive() then
        StopAllScanning(false)
        return
    end

    local hasFull = (not C_AuctionHouse.RequestMoreBrowseResults)
        or (C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults())

    if hasFull then
        if isFullCategoryScan then
            if fullScanStep < #SCAN_STEPS then
                isAutoPaging = false
                awaitingBatch = false
                fullScanStep = fullScanStep + 1
                pendingStepQuery = true
                TrySendCurrentStepQuery()
            else
                StopAllScanning(true)
            end
        else
            StopAllScanning(true)
        end
        return
    end

    if isFullCategoryScan then
        local step = SCAN_STEPS[fullScanStep]
        UpdateUIState(string.format("%s (%d)", step and step.name or "Syncing", syncedCount), nil)
    else
        UpdateUIState(string.format("Syncing... %d", syncedCount), nil)
    end

    local now = GetTime and GetTime() or 0
    if awaitingBatch and (now - lastRequestAt) < 1.1 then
        return
    end

    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        return
    end

    awaitingBatch = true
    lastRequestAt = now
    C_AuctionHouse.RequestMoreBrowseResults()
end

local function EnsureTicker()
    if not scanTicker and C_Timer and C_Timer.NewTicker then
        scanTicker = C_Timer.NewTicker(0.35, StepTick)
    end
end

function ns.StartFullCategoryScan()
    if not C_AuctionHouse or not C_AuctionHouse.SendBrowseQuery or not _G["AuctionHouseFrame"] or not _G["AuctionHouseFrame"]:IsShown() then
        ns.Print("Open the Auction House window first.")
        return
    end

    EnsureAuctionControls()
    ConfigureScanButton()

    isFullCategoryScan = true
    isAutoPaging = false
    fullScanStep = 1
    pendingStepQuery = true
    awaitingBatch = false
    processedBrowseCount = 0
    syncedCount = 0
    wipe(seenItems)

    EnsureTicker()
    UpdateUIState("Starting...", nil)
    TrySendCurrentStepQuery()
end

-- Instantly fetches exact AH prices for all sellable items currently in the player's bags
local function SyncPlayerBagItems()
    if not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then
        return
    end
    if not C_AuctionHouse or not C_AuctionHouse.SearchForItemKeys or not C_AuctionHouse.MakeItemKey then
        return
    end
    if not C_Container or not C_Container.GetContainerNumSlots or not C_Container.GetContainerItemInfo then
        return
    end
    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        return
    end

    local itemKeys = {}
    local seen = {}
    local maxBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4

    for bag = 0, maxBag do
        local numSlots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, numSlots do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.isBound and not seen[info.itemID] then
                seen[info.itemID] = true
                itemKeys[#itemKeys + 1] = C_AuctionHouse.MakeItemKey(info.itemID)
                if #itemKeys >= 100 then
                    break
                end
            end
        end
        if #itemKeys >= 100 then
            break
        end
    end

    if #itemKeys == 0 then
        return
    end

    local sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
    local sorts = { { sortOrder = sortOrder, reverseSort = false } }
    pcall(C_AuctionHouse.SearchForItemKeys, itemKeys, sorts)
end

local function ProcessCommoditySearchResults(itemID)
    if not itemID or not C_AuctionHouse or not C_AuctionHouse.GetNumCommoditySearchResults then
        return
    end

    local numResults = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
    if numResults and numResults > 0 then
        local cheapest = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, 1)
        if cheapest and cheapest.unitPrice and cheapest.unitPrice > 0 then
            ns.SetUnitPrice(itemID, cheapest.unitPrice, false)
        end
    end
end

local function ProcessItemSearchResults(itemKey)
    if not itemKey or not itemKey.itemID or not C_AuctionHouse or not C_AuctionHouse.GetNumItemSearchResults then
        return
    end

    local numResults = C_AuctionHouse.GetNumItemSearchResults(itemKey)
    if not numResults or numResults <= 0 then
        return
    end

    local lowestUnit = nil
    for i = 1, numResults do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info then
            local price = (info.buyoutAmount and info.buyoutAmount > 0 and info.buyoutAmount)
                or (info.bidAmount and info.bidAmount > 0 and info.bidAmount)
            if price and price > 0 then
                local qty = (info.quantity and info.quantity > 0) and info.quantity or 1
                local unitPrice = math.floor(price / qty)
                if unitPrice > 0 and (not lowestUnit or unitPrice < lowestUnit) then
                    lowestUnit = unitPrice
                end
            end
        end
    end

    if lowestUnit then
        ns.SetUnitPrice(itemKey.itemID, lowestUnit, false)
    end
end

local function AttachAuctionUI()
    if EnsureAuctionControls() then
        ConfigureScanButton()
        UpdateUIState(nil, nil)
        return true
    end
    return false
end

scanner:RegisterEvent("ADDON_LOADED")
scanner:RegisterEvent("AUCTION_HOUSE_SHOW")
scanner:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
scanner:RegisterEvent("AUCTION_HOUSE_CLOSED")
scanner:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
scanner:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
scanner:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
scanner:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
scanner:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")

scanner:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == "Blizzard_AuctionHouseUI" then
        AttachAuctionUI()

    elseif event == "AUCTION_HOUSE_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        if not AttachAuctionUI() and C_Timer and C_Timer.After then
            C_Timer.After(0.05, AttachAuctionUI)
        end

        if event == "AUCTION_HOUSE_SHOW" and C_Timer and C_Timer.After then
            C_Timer.After(0.35, function()
                AttachAuctionUI()
                if not isFullCategoryScan and not isAutoPaging then
                    SyncPlayerBagItems()
                end
            end)
        end

    elseif event == "AUCTION_HOUSE_CLOSED" then
        StopAllScanning(false)

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        awaitingBatch = false
        ProcessBrowseResults(true)
        isAutoPaging = true
        EnsureTicker()
        StepTick()

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        awaitingBatch = false
        ProcessBrowseResults(false)
        if isAutoPaging then
            StepTick()
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if isFullCategoryScan or isAutoPaging then
            StepTick()
        end

    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        if (isAutoPaging or isFullCategoryScan) and not IsBrowseViewActive() then
            StopAllScanning(false)
        end
        ProcessCommoditySearchResults(arg1)

    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        if (isAutoPaging or isFullCategoryScan) and not IsBrowseViewActive() then
            StopAllScanning(false)
        end
        ProcessItemSearchResults(arg1)
    end
end)

AttachAuctionUI()

