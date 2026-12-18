local addonName, ns = ...

local GetAddOnMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local tocVersion = GetAddOnMetadata and GetAddOnMetadata(addonName, "Version")
local VERSION = (tocVersion and not tocVersion:find("@", 1, true)) and tocVersion or "dev"

local manualTarget, manualRecipe

local PAD, ROW_H, COLS, STATUS_W = 12, 34, 2, 180
local WHITE = "Interface\\Buttons\\WHITE8x8"
local BAR = "Interface\\TargetingFrame\\UI-StatusBar"
local CHECK = "Interface\\RaidFrame\\ReadyCheck-Ready"

local GOLD = { 1, 0.82, 0 }
local GREEN = { 0.25, 0.85, 0.35 }
local RED = { 0.95, 0.3, 0.25 }
local ORANGE = { 1, 0.55, 0.2 }
local YELLOW = { 1, 0.85, 0.3 }

local DIFF = Enum.TradeskillRelativeDifficulty or { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
local DIFFICULTY_COLORS = {
    [DIFF.Optimal] = { 1, 0.5, 0.25 },
    [DIFF.Medium] = { 1, 1, 0 },
    [DIFF.Easy] = { 0.25, 0.75, 0.25 },
    [DIFF.Trivial] = { 0.5, 0.5, 0.5 },
}

local function DifficultyColor(info)
    if not info then return GOLD end
    if info.canSkillUp == false then return DIFFICULTY_COLORS[DIFF.Trivial] end
    return DIFFICULTY_COLORS[info.relativeDifficulty] or GOLD
end

local function Hex(c) return ("|cff%02x%02x%02x"):format(c[1] * 255, c[2] * 255, c[3] * 255) end

local requested = {}

local function RequestItem(id)
    if not requested[id] and C_Item.RequestLoadItemDataByID then
        requested[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
end

local function ItemName(id)
    local name = C_Item.GetItemNameByID(id)
    if not name then RequestItem(id) end
    return name or ("item " .. id)
end

local function OutputItemID(recipeID)
    local ok, out = pcall(C_TradeSkillUI.GetRecipeOutputItemData, recipeID)
    return ok and out and out.itemID or nil
end

local MAX_SKILL = 300

local function IsSkillMaxed(recipeID)
    local ok, prof = pcall(C_TradeSkillUI.GetProfessionInfoByRecipeID, recipeID)
    return ok and prof and (prof.skillLevel or 0) >= MAX_SKILL
end

local function NameColor(recipeID, info, outputID)
    if not IsSkillMaxed(recipeID) then
        local c = DifficultyColor(info)
        return c[1], c[2], c[3]
    end
    local quality = outputID and C_Item.GetItemQualityByID(outputID)
    if not quality then
        if outputID then RequestItem(outputID) end
        return 1, 1, 1
    end
    local r, g, b = C_Item.GetItemQualityColor(quality)
    return r, g, b
end

local function ItemIcon(id)
    return (C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or 134400
end

local function Analyze(recipeID, target)
    local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or not s or not s.reagentSlotSchematics then return nil end

    local rows = {}
    for _, slot in ipairs(s.reagentSlotSchematics) do
        local per = slot.quantityRequired or 0
        if slot.required ~= false and per > 0 and slot.reagents and #slot.reagents > 0 then
            local have, ids = 0, {}
            for _, r in ipairs(slot.reagents) do
                if r.itemID then
                    ids[#ids + 1] = r.itemID
                    have = have + (C_Item.GetItemCount(r.itemID, true) or 0)
                end
            end
            if #ids > 0 then
                rows[#rows + 1] = { id = ids[1], ids = ids, have = have, per = per, n = math.floor(have / per) }
            end
        end
    end
    if #rows == 0 then return nil end

    local limit, plenty = rows[1], rows[1]
    for _, x in ipairs(rows) do
        if x.n < limit.n then limit = x end
        if x.n > plenty.n then plenty = x end
    end

    local res = {
        recipeID = recipeID,
        name = s.name or ("recipe " .. recipeID),
        outputID = s.outputItemID or OutputItemID(recipeID),
        rows = rows,
        max = limit.n,
        limit = limit,
        plenty = plenty,
        target = target or plenty.n,
        manual = target ~= nil,
        balanced = limit.n == plenty.n,
        prices = ns.HasPrices(),
        cost = 0,
        unpriced = 0,
    }
    for _, x in ipairs(rows) do
        x.need = res.target * x.per
        x.missing = math.max(0, x.need - x.have)
        x.mail, x.alts, x.elsewhere, x.buy, x.unit = 0, nil, 0, x.missing, nil
        if x.missing > 0 then
            x.mail, x.alts = ns.Elsewhere(x.ids)
            x.elsewhere = x.mail
            for _, alt in ipairs(x.alts) do x.elsewhere = x.elsewhere + alt.count end
            x.buy = math.max(0, x.missing - x.elsewhere)
        end
        if res.prices and x.buy > 0 then
            x.unit = ns.UnitPrice(x.ids)
            if x.unit then
                res.cost = res.cost + x.unit * x.buy
            else
                res.unpriced = res.unpriced + 1
            end
        end
    end
    return res
end

local function CostText(res)
    if not res.prices or (res.cost == 0 and res.unpriced == 0) then return nil end
    local text = "Buying the rest costs about " .. ns.FormatMoney(res.cost)
    if res.unpriced > 0 then
        text = text .. (" + %d item%s with no AH price"):format(res.unpriced, res.unpriced == 1 and "" or "s")
    end
    return text .. "."
end

local function DetailText(res, x)
    local parts = {}
    if x.elsewhere > 0 then
        parts[1] = x.buy > 0 and ("%d in mail/alts · buy %d"):format(math.min(x.elsewhere, x.missing), x.buy)
            or "all in mail/alts"
    end
    if res.prices and x.buy > 0 then
        parts[#parts + 1] = x.unit and ns.FormatMoney(x.unit * x.buy) or "no AH price"
    end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

local function ChatLines(res)
    local out = {}
    if res.balanced then
        out[1] = ("%s: max %d"):format(res.name, res.max)
    else
        out[1] = ("%s: max %d, limited by %s (%d)"):format(res.name, res.max, ItemName(res.limit.id), res.limit.have)
    end
    local parts = {}
    for _, x in ipairs(res.rows) do
        if x.missing > 0 then
            local part = ("%d more %s"):format(x.missing, ItemName(x.id))
            if x.elsewhere > 0 then part = part .. (" (%d in mail/alts)"):format(x.elsewhere) end
            parts[#parts + 1] = part
        end
    end
    if res.target > 0 and (res.manual or not res.balanced) then
        out[2] = ("For %d crafts: %s"):format(res.target,
            #parts > 0 and ("need " .. table.concat(parts, ", ")) or "you have everything.")
    end
    local costLine = CostText(res)
    if costLine then out[#out + 1] = costLine end
    return out
end

local function Flat(frame, r, g, b, a, border)
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    frame:SetBackdropColor(r, g, b, a)
    local c = border or { 0.3, 0.3, 0.3, 1 }
    frame:SetBackdropBorderColor(c[1], c[2], c[3], c[4])
end

local function SmallButton(parent, label, width)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width or 20, 20)
    Flat(b, 0.12, 0.12, 0.12, 1)
    local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    t:SetPoint("CENTER")
    t:SetText(label)
    b.label = t
    b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 1) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.3, 0.3, 0.3, 1) end)
    return b
end

local panel, rowsPool, Refresh = nil, {}, nil

local pending = false
local function QueueRefresh()
    if pending then return end
    pending = true
    C_Timer.After(0, function() pending = false; Refresh() end)
end

local function UsesItem(itemID)
    local res = panel and panel.res
    if not res then return false end
    if res.outputID == itemID then return true end
    for _, x in ipairs(res.rows) do
        if x.id == itemID then return true end
    end
    return false
end

local function CraftingForm()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    return page and page.SchematicForm, page
end

local function CurrentRecipeID()
    local form = CraftingForm()
    if not form then return nil end
    local info = (form.GetRecipeInfo and form:GetRecipeInfo()) or form.currentRecipeInfo
    return info and info.recipeID
end

local function SetTarget(n)
    local id = CurrentRecipeID()
    if n and n >= 0 and id then
        manualTarget, manualRecipe = math.floor(n), id
    else
        manualTarget, manualRecipe = nil, nil
    end
    Refresh()
end

local function GetRow(i)
    if rowsPool[i] then return rowsPool[i] end
    local r = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    r:SetHeight(ROW_H - 4)
    Flat(r, 0.1, 0.1, 0.1, 0.9, { 0.2, 0.2, 0.2, 1 })

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW_H - 10, ROW_H - 10)
    r.icon:SetPoint("LEFT", 3, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    r.status = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    r.status:SetJustifyH("RIGHT")

    r.detail = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.detail:SetPoint("BOTTOMRIGHT", -8, 3)
    r.detail:SetJustifyH("RIGHT")
    r.detail:SetTextColor(0.75, 0.75, 0.75)

    r.check = r:CreateTexture(nil, "OVERLAY")
    r.check:SetSize(16, 16)
    r.check:SetPoint("RIGHT", -8, 0)
    r.check:SetTexture(CHECK)

    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 7, -1)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)

    r.count = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.count:SetPoint("TOPRIGHT", r, "TOPRIGHT", -STATUS_W, -5)
    r.count:SetJustifyH("RIGHT")
    r.name:SetPoint("RIGHT", r.count, "LEFT", -6, 0)

    r.barBg = r:CreateTexture(nil, "BACKGROUND", nil, 1)
    r.barBg:SetTexture(WHITE)
    r.barBg:SetVertexColor(0, 0, 0, 0.6)
    r.barBg:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 7, 1)
    r.barBg:SetPoint("RIGHT", r, "RIGHT", -STATUS_W, 0)
    r.barBg:SetHeight(5)

    r.bar = CreateFrame("StatusBar", nil, r)
    r.bar:SetStatusBarTexture(BAR)
    r.bar:SetAllPoints(r.barBg)
    r.bar:SetMinMaxValues(0, 1)

    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.itemID)
        local x = self.data
        if x and x.elsewhere > 0 then
            GameTooltip:AddLine(" ")
            if x.mail > 0 then GameTooltip:AddDoubleLine("Mail", x.mail, 1, 0.82, 0, 1, 1, 1) end
            for _, alt in ipairs(x.alts) do
                GameTooltip:AddDoubleLine(alt.name, alt.count, 1, 0.82, 0, 1, 1, 1)
            end
        end
        GameTooltip:Show()
        self:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.8)
    end)
    r:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
        self:SetBackdropBorderColor(0.2, 0.2, 0.2, 1)
    end)
    r:SetScript("OnMouseUp", function(self)
        if self.itemID and IsModifiedClick("CHATLINK") then
            local _, link = C_Item.GetItemInfo(self.itemID)
            if link then ChatEdit_InsertLink(link) end
        end
    end)

    rowsPool[i] = r
    return r
end

local function Build()
    panel = CreateFrame("Frame", "CraftNeedPanel", ProfessionsFrame, "BackdropTemplate")
    panel:SetPoint("TOPLEFT", ProfessionsFrame, "BOTTOMLEFT", 0, -3)
    panel:SetPoint("TOPRIGHT", ProfessionsFrame, "BOTTOMRIGHT", 0, -3)
    panel:SetHeight(100)
    panel:SetFrameStrata(ProfessionsFrame:GetFrameStrata())
    Flat(panel, 0.04, 0.04, 0.05, 0.94, { 0.35, 0.3, 0.2, 1 })

    local accent = panel:CreateTexture(nil, "BORDER")
    accent:SetTexture(WHITE)
    accent:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.7)
    accent:SetPoint("TOPLEFT", 1, -1)
    accent:SetPoint("TOPRIGHT", -1, -1)
    accent:SetHeight(2)

    local iconBorder = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    iconBorder:SetSize(38, 38)
    iconBorder:SetPoint("TOPLEFT", PAD, -PAD)
    Flat(iconBorder, 0, 0, 0, 1, { GOLD[1], GOLD[2], GOLD[3], 0.6 })
    panel.iconBorder = iconBorder
    panel.icon = iconBorder:CreateTexture(nil, "ARTWORK")
    panel.icon:SetPoint("TOPLEFT", 1, -1)
    panel.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    panel.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", iconBorder, "TOPRIGHT", 10, -2)
    panel.title:SetJustifyH("LEFT")

    panel.sub = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.sub:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -5)
    panel.sub:SetJustifyH("LEFT")

    local badge = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    badge:SetSize(70, 38)
    badge:SetPoint("TOPRIGHT", -PAD, -PAD)
    Flat(badge, 0.08, 0.15, 0.08, 1, { GREEN[1], GREEN[2], GREEN[3], 0.7 })
    local badgeLabel = badge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    badgeLabel:SetPoint("TOP", 0, -4)
    badgeLabel:SetText("CAN MAKE")
    badgeLabel:SetTextColor(0.7, 0.7, 0.7)
    panel.max = badge:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.max:SetPoint("BOTTOM", 0, 4)
    panel.badge = badge

    local plan = CreateFrame("Frame", nil, panel)
    plan:SetSize(200, 38)
    plan:SetPoint("RIGHT", badge, "LEFT", -16, 0)

    local auto = SmallButton(plan, "Auto", 40)
    auto:SetPoint("TOPRIGHT", 0, 0)
    auto:SetScript("OnClick", function() SetTarget(nil) end)
    panel.auto = auto

    local plus = SmallButton(plan, "+")
    plus:SetPoint("RIGHT", auto, "LEFT", -6, 0)

    local box = CreateFrame("EditBox", nil, plan, "BackdropTemplate")
    box:SetSize(44, 20)
    box:SetPoint("RIGHT", plus, "LEFT", -3, 0)
    Flat(box, 0, 0, 0, 1)
    box:SetFontObject("GameFontHighlight")
    box:SetJustifyH("CENTER")
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(4)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus(); SetTarget(tonumber(self:GetText())) end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); Refresh() end)
    panel.box = box

    local minus = SmallButton(plan, "-")
    minus:SetPoint("RIGHT", box, "LEFT", -3, 0)

    local planLabel = plan:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    planLabel:SetPoint("RIGHT", minus, "LEFT", -6, 0)
    planLabel:SetText("PLAN")
    planLabel:SetTextColor(0.7, 0.7, 0.7)

    plus:SetScript("OnClick", function() SetTarget((panel.res and panel.res.target or 0) + (IsShiftKeyDown() and 5 or 1)) end)
    minus:SetScript("OnClick", function() SetTarget(math.max(0, (panel.res and panel.res.target or 0) - (IsShiftKeyDown() and 5 or 1))) end)

    panel.planHint = plan:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.planHint:SetPoint("BOTTOMRIGHT", 0, 0)
    panel.planHint:SetJustifyH("RIGHT")

    local div = panel:CreateTexture(nil, "BORDER")
    div:SetTexture(WHITE)
    div:SetVertexColor(1, 1, 1, 0.08)
    div:SetPoint("TOPLEFT", PAD, -(PAD + 38 + 8))
    div:SetPoint("TOPRIGHT", -PAD, -(PAD + 38 + 8))
    div:SetHeight(1)

    panel.summary = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.summary:SetJustifyH("LEFT")

    panel:SetScript("OnShow", function(self)
        self:RegisterEvent("BAG_UPDATE_DELAYED")
        self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    end)
    panel:SetScript("OnHide", function(self) self:UnregisterAllEvents() end)
    panel:SetScript("OnEvent", function(_, event, itemID, success)
        if event == "GET_ITEM_INFO_RECEIVED" and not (success and UsesItem(itemID)) then return end
        QueueRefresh()
    end)
    panel:Hide()
end

Refresh = function()
    if not panel then return end
    local _, page = CraftingForm()
    local recipeID = CurrentRecipeID()
    if not recipeID or not ProfessionsFrame:IsShown() or (page and not page:IsShown()) then
        panel:Hide()
        return
    end
    if manualRecipe ~= recipeID then manualTarget, manualRecipe = nil, nil end

    local res = Analyze(recipeID, manualTarget)
    panel.res = res
    if not res then panel:Hide() return end

    local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
    panel.icon:SetTexture((info and info.icon) or 134400)
    panel.title:SetText(res.name)
    local nr, ng, nb = NameColor(recipeID, info, res.outputID)
    panel.title:SetTextColor(nr, ng, nb)
    panel.iconBorder:SetBackdropBorderColor(nr, ng, nb, 0.9)
    if res.balanced then
        panel.sub:SetText(res.max > 0 and "All reagents are evenly stocked." or "You have none of the reagents.")
        panel.sub:SetTextColor(0.7, 0.7, 0.7)
    else
        panel.sub:SetText(("Limited by  |T%d:14:14:0:0:64:64:5:59:5:59|t %s%s|r  (%d of %d per craft)"):format(
            ItemIcon(res.limit.id), Hex(ORANGE), ItemName(res.limit.id), res.limit.have, res.limit.per))
        panel.sub:SetTextColor(0.85, 0.85, 0.85)
    end

    local mc = res.max > 0 and GREEN or RED
    panel.max:SetText(res.max)
    panel.max:SetTextColor(mc[1], mc[2], mc[3])
    panel.badge:SetBackdropBorderColor(mc[1], mc[2], mc[3], 0.7)
    panel.badge:SetBackdropColor(mc[1] * 0.15, mc[2] * 0.15, mc[3] * 0.15, 1)

    if not panel.box:HasFocus() then panel.box:SetText(res.target) end
    panel.auto.label:SetTextColor(res.manual and 1 or 0.5, res.manual and 0.82 or 0.5, res.manual and 0 or 0.5)
    if res.manual then
        panel.planHint:SetText("custom amount")
    else
        panel.planHint:SetText(("auto: uses all %s"):format(ItemName(res.plenty.id)))
    end

    local width = panel:GetWidth() - PAD * 2
    local colW = (width - (COLS - 1) * 8) / COLS
    local top = PAD + 38 + 16
    local totalMissing = 0
    for i, x in ipairs(res.rows) do
        local r = GetRow(i)
        local col, line = (i - 1) % COLS, math.floor((i - 1) / COLS)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", PAD + col * (colW + 8), -(top + line * ROW_H))
        r:SetWidth(colW)
        r.itemID = x.id
        r.data = x
        r.icon:SetTexture(ItemIcon(x.id))
        r.name:SetText(ItemName(x.id))

        local isLimit = (x == res.limit) and not res.balanced
        r.name:SetTextColor(isLimit and ORANGE[1] or 1, isLimit and ORANGE[2] or 1, isLimit and ORANGE[3] or 1)

        if x.need > 0 then
            r.count:SetText(("%d / %d"):format(x.have, x.need))
            r.bar:SetValue(math.min(1, x.have / x.need))
        else
            r.count:SetText(("%d  (%d each)"):format(x.have, x.per))
            r.bar:SetValue(x.have > 0 and 1 or 0)
        end

        if x.missing > 0 then
            totalMissing = totalMissing + 1
            r.bar:SetStatusBarColor(RED[1], RED[2], RED[3])
            local sc = x.buy > 0 and RED or YELLOW
            r.status:SetText(("need %d"):format(x.missing))
            r.status:SetTextColor(sc[1], sc[2], sc[3])
            local detail = DetailText(res, x)
            r.detail:SetText(detail or "")
            r.status:ClearAllPoints()
            if detail then
                r.status:SetPoint("TOPRIGHT", -8, -3)
            else
                r.status:SetPoint("RIGHT", -8, 0)
            end
            r.status:Show(); r.detail:Show(); r.check:Hide()
        else
            r.bar:SetStatusBarColor(GREEN[1], GREEN[2], GREEN[3])
            r.status:Hide(); r.detail:Hide(); r.check:Show()
        end
        r:Show()
    end
    for i = #res.rows + 1, #rowsPool do rowsPool[i]:Hide() end

    local lines = math.ceil(#res.rows / COLS)
    local bottom = top + lines * ROW_H

    if res.target > 0 then
        if totalMissing == 0 then
            panel.summary:SetText(("%sReady:|r you have everything for %d crafts."):format(Hex(GREEN), res.target))
        else
            local text = ("To craft %s%d|r you are short on %s%d|r reagent%s.")
                :format(Hex(GOLD), res.target, Hex(RED), totalMissing, totalMissing == 1 and "" or "s")
            local cost = CostText(res)
            panel.summary:SetText(cost and (text .. " " .. cost) or text)
        end
    else
        panel.summary:SetText("Set a plan amount to see what you need.")
    end
    panel.summary:ClearAllPoints()
    panel.summary:SetPoint("TOPLEFT", PAD, -(bottom + 2))
    panel:SetHeight(bottom + 2 + 14 + PAD - 4)
    panel:Show()
end

local function SetupUI()
    if panel or not ProfessionsFrame then return end
    Build()
    local form, page = CraftingForm()
    if form and form.Init then
        hooksecurefunc(form, "Init", QueueRefresh)
    end
    if page then
        page:HookScript("OnShow", QueueRefresh)
        page:HookScript("OnHide", function() panel:Hide() end)
    end
    ProfessionsFrame:HookScript("OnShow", function()
        ns.ClearStock()
        QueueRefresh()
    end)
    ProfessionsFrame:HookScript("OnHide", function() panel:Hide() end)
    ns.WatchStock(function() if panel:IsShown() then QueueRefresh() end end)
    Refresh()
end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
    EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", SetupUI)
else
    local f = CreateFrame("Frame")
    f:RegisterEvent("ADDON_LOADED")
    f:SetScript("OnEvent", function(_, _, name) if name == "Blizzard_Professions" then SetupUI() end end)
end

SLASH_CRAFTNEED1 = "/need"
SLASH_CRAFTNEED2 = "/craftneed"
SlashCmdList.CRAFTNEED = function(msg)
    if msg and msg:lower():match("^%s*version") then
        print("|cff33ff99CraftNeed|r: version " .. VERSION)
        return
    end
    local recipeID = CurrentRecipeID()
    if not recipeID then
        print("|cff33ff99CraftNeed|r: open a profession and select a recipe first.")
        return
    end
    local n = tonumber(msg)
    if n and n > 0 then
        manualTarget, manualRecipe = math.floor(n), recipeID
    else
        manualTarget, manualRecipe = nil, nil
    end
    local res = Analyze(recipeID, manualTarget)
    if not res then
        print("|cff33ff99CraftNeed|r: this recipe has no item reagents.")
        return
    end
    for _, line in ipairs(ChatLines(res)) do print("|cff33ff99CraftNeed|r: " .. line) end
    Refresh()
end
