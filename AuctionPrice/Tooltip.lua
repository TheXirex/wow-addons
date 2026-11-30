local _, ns = ...

local LINE_PREFIX = "Auction price:"
local PLACEHOLDER_TEXT = "|cff9d9d9dNo data|r"

-- Official localized Blizzard tooltip strings that mark an item as non-auctionable
local NON_AUCTIONABLE_TEXT = {}
for _, globalKey in ipairs({
    "ITEM_SOULBOUND",
    "ITEM_BIND_ON_PICKUP",
    "ITEM_BIND_QUEST",
    "ITEM_CONJURED",
    "ITEM_ACCOUNTBOUND",
    "ITEM_BNETACCOUNTBOUND",
    "ITEM_BIND_TO_ACCOUNT",
    "ITEM_BIND_TO_BNETACCOUNT",
    "ITEM_ACCOUNTBOUND_UNTIL_EQUIP",
}) do
    local value = _G[globalKey]
    if type(value) == "string" and value ~= "" then
        NON_AUCTIONABLE_TEXT[value] = true
    end
end

-- Stores stack and bind info for the slot currently hovered in GameTooltip
local hoveredSlot = {
    tooltip = nil,
    itemID = nil,
    count = nil,
    isBound = nil,
}

local function ResetHoveredSlot(tooltip)
    if tooltip then
        tooltip._apLineAdded = nil
    end
    if not tooltip or hoveredSlot.tooltip == tooltip then
        hoveredSlot.tooltip = nil
        hoveredSlot.itemID = nil
        hoveredSlot.count = nil
        hoveredSlot.isBound = nil
    end
end

local function RecordHoveredSlot(tooltip, itemID, count, isBound)
    if itemID then
        hoveredSlot.tooltip = tooltip
        hoveredSlot.itemID = itemID
        hoveredSlot.count = (count and count > 0) and count or 1
        hoveredSlot.isBound = isBound and true or false
    else
        hoveredSlot.tooltip = nil
        hoveredSlot.itemID = nil
        hoveredSlot.count = nil
        hoveredSlot.isBound = nil
    end
end

local function HookTooltipClear(tip)
    if not tip or tip._apClearHooked or not tip.HookScript then
        return
    end
    tip._apClearHooked = true
    tip:HookScript("OnTooltipCleared", ResetHoveredSlot)
    tip:HookScript("OnHide", ResetHoveredSlot)
end

-- Secure post-hooks to capture exact stack counts and bound state
if GameTooltip then
    HookTooltipClear(GameTooltip)
    HookTooltipClear(ItemRefTooltip)
    HookTooltipClear(ShoppingTooltip1)
    HookTooltipClear(ShoppingTooltip2)

    if GameTooltip.SetBagItem and C_Container and C_Container.GetContainerItemInfo then
        hooksecurefunc(GameTooltip, "SetBagItem", function(tip, bag, slot)
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info then
                RecordHoveredSlot(tip, info.itemID, info.stackCount, info.isBound)
            end
        end)
    end

    if GameTooltip.SetInventoryItem then
        hooksecurefunc(GameTooltip, "SetInventoryItem", function(tip, unit, slot)
            local id = GetInventoryItemID and GetInventoryItemID(unit, slot)
            local count = GetInventoryItemCount and GetInventoryItemCount(unit, slot)
            local isBound = false
            if unit == "player" and ItemLocation and ItemLocation.CreateFromEquipmentSlot and C_Item and C_Item.IsBound then
                local ok, loc = pcall(ItemLocation.CreateFromEquipmentSlot, ItemLocation, slot)
                if ok and loc and loc.IsValid and loc:IsValid() then
                    isBound = C_Item.IsBound(loc)
                end
            end
            if id then
                RecordHoveredSlot(tip, id, count, isBound)
            end
        end)
    end

    if GameTooltip.SetInboxItem and GetInboxItem then
        hooksecurefunc(GameTooltip, "SetInboxItem", function(tip, msgIndex, attachIndex)
            local _, itemID, _, count = GetInboxItem(msgIndex, attachIndex or 1)
            if itemID then
                RecordHoveredSlot(tip, itemID, count, false)
            end
        end)
    end

    if GameTooltip.SetLootItem and GetLootSlotInfo and GetLootSlotLink then
        hooksecurefunc(GameTooltip, "SetLootItem", function(tip, slot)
            local link = GetLootSlotLink(slot)
            local itemID = link and tonumber(link:match("item:(%d+)"))
            local _, _, quantity = GetLootSlotInfo(slot)
            if itemID then
                RecordHoveredSlot(tip, itemID, quantity, false)
            end
        end)
    end
end

local function GetOwnerContainerInfo(tooltip, itemID)
    if not C_Container or not C_Container.GetContainerItemInfo then
        return nil
    end

    local owner = (tooltip and tooltip.GetOwner and tooltip:GetOwner())
    if not owner and GetMouseFoci then
        local foci = GetMouseFoci()
        owner = foci and foci[1]
    end

    if owner and type(owner) == "table" then
        local bag = (owner.GetBagID and owner:GetBagID()) or owner.bagID
        local slot = (owner.GetSlotIndex and owner:GetSlotIndex()) or owner.slotID or (owner.GetID and owner:GetID())
        if type(bag) == "number" and type(slot) == "number" and slot > 0 then
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == itemID then
                return info, owner
            end
        end
        return nil, owner
    end

    return nil, nil
end

local function IsItemAuctionable(tooltip, itemID, data)
    -- 1. Check bound status captured from hovered slot
    if hoveredSlot.tooltip == tooltip and hoveredSlot.itemID == itemID and hoveredSlot.isBound then
        return false
    end

    -- 2. Check container slot fallback (e.g. custom bag addons)
    local containerInfo = GetOwnerContainerInfo(tooltip, itemID)
    if containerInfo and containerInfo.isBound then
        return false
    end

    -- 3. Check item static bindType (0 = None, 2 = BoE, 3 = BoU are auctionable; 1 = BoP, 4 = Quest, etc. are not)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getItemInfo then
        local _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = getItemInfo(itemID)
        if type(bindType) == "number" and bindType ~= 0 and bindType ~= 2 and bindType ~= 3 then
            return false
        end
    end

    -- 4. Check tooltip lines for Soulbound, BoP, Quest Item, Conjured, or Account Bound
    if data and type(data.lines) == "table" then
        for i = 1, math.min(#data.lines, 10) do
            local line = data.lines[i]
            if line and line.leftText and NON_AUCTIONABLE_TEXT[line.leftText] then
                return false
            end
        end
    end

    local tipName = tooltip.GetName and tooltip:GetName()
    if tipName and tooltip.NumLines then
        for i = 1, math.min(tooltip:NumLines(), 10) do
            local fs = _G[tipName .. "TextLeft" .. i]
            local text = fs and fs:GetText()
            if text and NON_AUCTIONABLE_TEXT[text] then
                return false
            end
        end
    end

    return true
end

local function ResolveStackCount(tooltip, itemID)
    if hoveredSlot.tooltip == tooltip and hoveredSlot.itemID == itemID and hoveredSlot.count then
        return hoveredSlot.count
    end

    local containerInfo, owner = GetOwnerContainerInfo(tooltip, itemID)
    if containerInfo and containerInfo.stackCount and containerInfo.stackCount > 0 then
        return containerInfo.stackCount
    end

    if owner and type(owner.count) == "number" and owner.count > 1 then
        return owner.count
    end

    return 1
end

local function ExtractItemID(tooltip, data)
    if data and type(data.id) == "number" then
        return data.id
    end

    if tooltip and tooltip.GetItem then
        local _, link = tooltip:GetItem()
        if type(link) == "string" then
            return tonumber(link:match("item:(%d+)"))
        end
    end

    return nil
end

local function AppendAuctionPriceToTooltip(tooltip, data)
    if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then
        return
    end

    HookTooltipClear(tooltip)

    if tooltip._apLineAdded or (data and data._apAdded) then
        return
    end

    local itemID = ExtractItemID(tooltip, data)
    if not itemID then
        return
    end

    if not IsItemAuctionable(tooltip, itemID, data) then
        return
    end

    tooltip._apLineAdded = true
    if data then
        data._apAdded = true
    end

    local unitPrice = ns.GetUnitPrice(itemID)
    if unitPrice and unitPrice > 0 then
        local stackCount = ResolveStackCount(tooltip, itemID)
        if not stackCount or stackCount < 1 then
            stackCount = 1
        end
        local moneyText = ns.FormatMoney(unitPrice * stackCount)
        if moneyText then
            tooltip:AddLine(LINE_PREFIX .. "  " .. moneyText, 1, 1, 1)
            return
        end
    end

    tooltip:AddLine(LINE_PREFIX .. "  " .. PLACEHOLDER_TEXT, 1, 1, 1)
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, AppendAuctionPriceToTooltip)
else
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip, ShoppingTooltip1, ShoppingTooltip2 }) do
        if tip and tip.HookScript then
            HookTooltipClear(tip)
            pcall(tip.HookScript, tip, "OnTooltipSetItem", function(self)
                AppendAuctionPriceToTooltip(self, nil)
            end)
        end
    end
end
