local addonName, ns = ...

local function GudaBagsCounts(itemID)
    local getCounts = GudaBags and GudaBags.API and GudaBags.API.GetItemCounts
    local list = getCounts and getCounts(itemID)
    if not list then return nil end
    local faction = UnitFactionGroup("player")
    local mail, alts = 0, {}
    for _, c in ipairs(list) do
        if c.isCurrent then
            mail = c.mail or 0
        elseif c.sameRealm and c.faction == faction then
            local n = (c.bags or 0) + (c.bank or 0) + (c.mail or 0)
            if n > 0 then alts[#alts + 1] = { name = c.name, count = n } end
        end
    end
    return mail, alts
end

local function SyndicatorCounts(itemID)
    local api = Syndicator and Syndicator.API
    if not (api and api.IsReady and api.IsReady()) then return nil end
    local me = api.GetCurrentCharacter()
    local info = api.GetInventoryInfoByItemID(itemID, true, true)
    local mail, alts = 0, {}
    for _, c in ipairs(info and info.characters or {}) do
        local key = c.character
        if c.realmNormalized and not key:find("-", 1, true) then
            key = key .. "-" .. c.realmNormalized
        end
        if key == me then
            mail = c.mail or 0
        else
            local record = api.GetByCharacterFullName(key)
            local details = record and record.details
            if not (details and details.hidden) then
                local n = (c.bags or 0) + (c.bank or 0) + (c.mail or 0)
                if n > 0 then alts[#alts + 1] = { name = key:match("^[^-]+") or key, count = n } end
            end
        end
    end
    return mail, alts
end

local function BagnonSlotCount(data, itemID)
    if type(data) ~= "string" then return 0 end
    local id = tonumber(data) or tonumber(data:match("%d+"))
    if id ~= itemID then return 0 end
    return tonumber(data:match(";(%d+)$")) or 1
end

local function BagnonCounts(itemID)
    local bagnon = _G.Bagnon or _G.Bagnonium
    local me = bagnon and bagnon.player
    if not (me and bagnon.Owners and bagnon.TooltipCounts) then return nil end

    local mail = 0
    for _, data in pairs(me.mail or {}) do mail = mail + BagnonSlotCount(data, itemID) end

    local alts = {}
    for _, owner in bagnon.Owners:Iterate() do
        if owner ~= me and not owner.isguild and owner.realm == me.realm and owner.faction == me.faction then
            if not owner.counts then bagnon.TooltipCounts:CountItems(owner) end
            local c = owner.counts or {}
            local n = (c.bags and c.bags[itemID] or 0) + (c.bank and c.bank[itemID] or 0)
                + (c.mail and c.mail[itemID] or 0)
            if n > 0 then alts[#alts + 1] = { name = owner.name, count = n } end
        end
    end
    return mail, alts
end

local SOURCES = { GudaBagsCounts, SyndicatorCounts, BagnonCounts }
local NONE = {}
local cache = {}

local function Lookup(itemID)
    local hit = cache[itemID]
    if not hit then
        hit = { mail = 0, alts = NONE }
        for _, source in ipairs(SOURCES) do
            local ok, mail, alts = pcall(source, itemID)
            if ok and mail then
                hit.mail, hit.alts = mail, alts
                break
            end
        end
        cache[itemID] = hit
    end
    return hit.mail, hit.alts
end

function ns.Elsewhere(ids)
    if #ids == 1 then return Lookup(ids[1]) end
    local mail, alts, byName = 0, {}, {}
    for _, id in ipairs(ids) do
        local m, list = Lookup(id)
        mail = mail + m
        for _, alt in ipairs(list) do
            local entry = byName[alt.name]
            if entry then
                entry.count = entry.count + alt.count
            else
                entry = { name = alt.name, count = alt.count }
                byName[alt.name] = entry
                alts[#alts + 1] = entry
            end
        end
    end
    return mail, alts
end

function ns.ClearStock()
    wipe(cache)
end

local function Auctionator()
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    return api and api.GetAuctionPriceByItemID and api
end

function ns.HasPrices()
    return Auctionator() ~= nil
end

function ns.UnitPrice(ids)
    local api = Auctionator()
    if not api then return nil end
    local best
    for _, id in ipairs(ids) do
        local ok, price = pcall(api.GetAuctionPriceByItemID, addonName, id)
        if ok and price and (not best or price < best) then best = price end
    end
    return best
end

local GOLD_ICON = " |TInterface\\MoneyFrame\\UI-GoldIcon:0:0:0:0|t"
local SILVER_ICON = " |TInterface\\MoneyFrame\\UI-SilverIcon:0:0:0:0|t"
local COPPER_ICON = " |TInterface\\MoneyFrame\\UI-CopperIcon:0:0:0:0|t"
local GAP = " "

function ns.FormatMoney(copper)
    copper = math.floor(copper + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then
        return s > 0 and (g .. GOLD_ICON .. GAP .. s .. SILVER_ICON) or (g .. GOLD_ICON)
    elseif s > 0 then
        return c > 0 and (s .. SILVER_ICON .. GAP .. c .. COPPER_ICON) or (s .. SILVER_ICON)
    end
    return c .. COPPER_ICON
end

function ns.WatchStock(onChange)
    local function stockChanged()
        wipe(cache)
        onChange()
    end

    local mailWatcher = CreateFrame("Frame")
    mailWatcher:RegisterEvent("MAIL_INBOX_UPDATE")
    mailWatcher:RegisterEvent("MAIL_CLOSED")
    mailWatcher:SetScript("OnEvent", stockChanged)

    local api = Auctionator()
    if api and api.RegisterForDBUpdate then
        pcall(api.RegisterForDBUpdate, addonName, onChange)
    end
    local registry = Syndicator and Syndicator.CallbackRegistry
    if registry and registry.RegisterCallback then
        pcall(registry.RegisterCallback, registry, "Ready", stockChanged, ns)
        pcall(registry.RegisterCallback, registry, "MailCacheUpdate", stockChanged, ns)
    end
end
