local addonName, ns = ...

ns.ADDON_NAME = addonName

local GOLD_ICON   = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local function InitDB()
    if type(AuctionPriceDB) ~= "table" then
        AuctionPriceDB = {}
    end
    if type(AuctionPriceDB.prices) ~= "table" then
        AuctionPriceDB.prices = {}
    end
end

-- Formats copper amount identically to WoW's native Sell Price line (white numbers + coin icons)
function ns.FormatMoney(copper)
    if not copper or copper <= 0 then
        return nil
    end

    copper = math.floor(copper + 0.5)

    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local remCopper = copper % 100

    local parts = {}
    if gold > 0 then
        local goldText = BreakUpLargeNumbers and BreakUpLargeNumbers(gold) or tostring(gold)
        parts[#parts + 1] = goldText .. GOLD_ICON
    end
    if silver > 0 or (gold > 0 and remCopper > 0) then
        parts[#parts + 1] = tostring(silver) .. SILVER_ICON
    end
    if remCopper > 0 or #parts == 0 then
        parts[#parts + 1] = tostring(remCopper) .. COPPER_ICON
    end

    return table.concat(parts, " ")
end

function ns.GetUnitPrice(itemID)
    if not itemID or not AuctionPriceDB or not AuctionPriceDB.prices then
        return nil
    end
    return AuctionPriceDB.prices[itemID]
end

function ns.SetUnitPrice(itemID, unitPrice, keepLowest)
    if not itemID or not unitPrice or unitPrice <= 0 then
        return false
    end

    unitPrice = math.floor(unitPrice)
    if unitPrice <= 0 then
        return false
    end

    local prices = AuctionPriceDB.prices
    if keepLowest and prices[itemID] and prices[itemID] <= unitPrice then
        return false
    end

    prices[itemID] = unitPrice
    return true
end

function ns.CountKnownItems()
    if not AuctionPriceDB or not AuctionPriceDB.prices then
        return 0
    end
    local count = 0
    for _ in pairs(AuctionPriceDB.prices) do
        count = count + 1
    end
    return count
end

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99AuctionPrice:|r " .. tostring(msg))
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:SetScript("OnEvent", function(self, event, loadedName)
    if event == "ADDON_LOADED" and loadedName == addonName then
        InitDB()
        self:UnregisterEvent("ADDON_LOADED")
    end
end)

SLASH_AUCTIONPRICE1 = "/auctionprice"
SLASH_AUCTIONPRICE2 = "/ap"
SlashCmdList["AUCTIONPRICE"] = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    if cmd == "clear" or cmd == "reset" then
        AuctionPriceDB.prices = {}
        AuctionPriceDB.lastScan = nil
        ns.Print("Price database cleared.")
    elseif cmd == "scan" then
        if ns.StartFullCategoryScan then
            ns.StartFullCategoryScan()
        end
    else
        local count = ns.CountKnownItems()
        local lastScanText = "never"
        if AuctionPriceDB.lastScan then
            local mins = math.floor((time() - AuctionPriceDB.lastScan) / 60)
            if mins < 1 then
                lastScanText = "just now"
            elseif mins < 60 then
                lastScanText = mins .. "m ago"
            else
                lastScanText = math.floor(mins / 60) .. "h ago"
            end
        end
        ns.Print(string.format("Cached items: %d (last scan: %s). Commands: /ap scan, /ap clear", count, lastScanText))
    end
end
