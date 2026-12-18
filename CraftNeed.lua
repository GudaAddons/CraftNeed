local addonName, ns = ...

local GetAddOnMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
local tocVersion = GetAddOnMetadata and GetAddOnMetadata(addonName, "Version")
local VERSION = (tocVersion and not tocVersion:find("@", 1, true)) and tocVersion or "dev"

local manualTarget, manualRecipe

local PAD, ROW_H, COLS, COL_GAP, STATUS_W = 12, 42, 2, 16, 180
local ICON, HEADER_ICON, CHEVRON_W = 24, 38, 14
local ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local CHECK = "Interface\\RaidFrame\\ReadyCheck-Ready"

local THIN = "Fonts\\ARIALN.TTF"
local NumberFont = CreateFont("CraftNeedNumberFont")
NumberFont:SetFont(THIN, 15, "")
NumberFont:SetShadowOffset(1, -1)
local SmallFont = CreateFont("CraftNeedSmallFont")
SmallFont:SetFont(THIN, 12, "")
SmallFont:SetShadowOffset(1, -1)

local GOLD = { 1, 0.82, 0 }
local GREEN = { 0.25, 0.85, 0.35 }
local RED = { 0.95, 0.3, 0.25 }
local ORANGE = { 1, 0.55, 0.2 }
local YELLOW = { 1, 0.85, 0.3 }
local BLUE = { 0.3, 0.6, 1 }
local PURPLE = { 0.7, 0.45, 1 }
local SEGMENT_COLORS = { GREEN, BLUE, YELLOW, PURPLE }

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
            local have, bags, ids = 0, 0, {}
            for _, r in ipairs(slot.reagents) do
                if r.itemID then
                    ids[#ids + 1] = r.itemID
                    have = have + (C_Item.GetItemCount(r.itemID, true) or 0)
                    bags = bags + (C_Item.GetItemCount(r.itemID, false) or 0)
                end
            end
            if #ids > 0 then
                rows[#rows + 1] = {
                    id = ids[1], ids = ids, have = have, bags = bags, bank = math.max(0, have - bags),
                    per = per, n = math.floor(have / per),
                }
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
    if x.buy == 0 then return nil end
    local parts = {}
    if x.elsewhere > 0 then
        parts[1] = ("%d in mail/alts"):format(x.elsewhere)
    end
    if res.prices then
        parts[#parts + 1] = x.unit and ns.FormatMoney(x.unit * x.buy) or "no AH price"
    end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

local function SummaryText(res)
    if res.target <= 0 then return "Set a plan amount to see what you need." end
    local short = 0
    for _, x in ipairs(res.rows) do
        if x.missing > 0 then short = short + 1 end
    end
    if short == 0 then
        return ("%sReady:|r you have everything for %d crafts."):format(Hex(GREEN), res.target)
    end
    local text = ("To craft %s%d|r you are short on %s%d|r reagent%s.")
        :format(Hex(GOLD), res.target, Hex(RED), short, short == 1 and "" or "s")
    local cost = CostText(res)
    return cost and (text .. " " .. cost) or text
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

local function Solid(parent, layer, r, g, b, a, sublevel)
    local t = parent:CreateTexture(nil, layer, nil, sublevel)
    t:SetColorTexture(r, g, b, a)
    return t
end

local THEMES = {
    minimal = {
        bg = { color = { 0.03, 0.03, 0.04, 0.92 } },
        accent = true,
        divider = { color = { 1, 1, 1, 0.06 }, height = 1 },
        hover = { color = { 1, 1, 1, 0.04 } },
        track = { 1, 1, 1, 0.06 },
        nameFont = "GameFontHighlight",
        numberFont = NumberFont,
        smallFont = SmallFont,
    },
    blizzard = {
        border = "ButtonFrameTemplateNoPortrait",
        side = 6,
        titleBar = 22,
        bg = { atlas = "Profession-Background-Overview", file = "Interface\\FrameGeneral\\UI-Background-Rock" },
        divider = { atlas = "Options_HorizontalDivider", tint = GOLD, color = { GOLD[1], GOLD[2], GOLD[3], 0.4 }, height = 2 },
        hover = { atlas = "Professions_Recipe_Hover", alpha = 0.5, color = { 1, 1, 1, 0.06 } },
        slot = { bg = "Professions-Slot-bg", frame = "Professions-Slot-Frame" },
        track = { 0, 0, 0, 0.5 },
        nameFont = "GameFontHighlight_NoShadow",
        numberFont = "Number14FontWhite",
        smallFont = "GameFontHighlightSmall",
    },
}
local DEFAULT_THEME = "blizzard"

local function ThemeName()
    local name = CraftNeedDB and CraftNeedDB.theme
    return THEMES[name] and name or DEFAULT_THEME
end

local function Theme()
    return THEMES[ThemeName()]
end

local function HasAtlas(name)
    return name ~= nil and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

local function Font(spec)
    if type(spec) == "string" then return _G[spec] or GameFontHighlightSmall end
    return spec
end

local function Paint(texture, spec)
    texture:SetHorizTile(false)
    texture:SetVertTile(false)
    if HasAtlas(spec.atlas) then
        texture:SetAtlas(spec.atlas)
    elseif spec.file then
        texture:SetTexture(spec.file, "REPEAT", "REPEAT")
        texture:SetHorizTile(true)
        texture:SetVertTile(true)
    else
        local c = spec.color or { 0, 0, 0, 0 }
        texture:SetColorTexture(c[1], c[2], c[3], c[4])
        texture:SetVertexColor(1, 1, 1)
        texture:SetAlpha(1)
        return
    end
    local tint = spec.tint
    texture:SetVertexColor(tint and tint[1] or 1, tint and tint[2] or 1, tint and tint[3] or 1)
    texture:SetAlpha(spec.alpha or 1)
end

local function ArrowButton(parent, pointsLeft)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(16, 16)
    local t = b:CreateTexture(nil, "ARTWORK")
    t:SetAllPoints()
    t:SetTexture(ARROW)
    if pointsLeft then t:SetTexCoord(1, 0, 0, 1) end
    t:SetVertexColor(0.8, 0.8, 0.8)
    b:SetAlpha(0.6)
    b:SetScript("OnEnter", function(self) self:SetAlpha(1) end)
    b:SetScript("OnLeave", function(self) self:SetAlpha(0.6) end)
    return b
end

local COLLAPSE_ART = { [true] = "RedButton-Expand", [false] = "RedButton-Condense" }

local function SetCollapseArt(button, collapsed)
    local atlas = COLLAPSE_ART[collapsed]
    if HasAtlas(atlas) then
        button:SetNormalAtlas(atlas)
        button:SetPushedAtlas(HasAtlas(atlas .. "-pressed") and atlas .. "-pressed" or atlas)
        if HasAtlas("RedButton-Highlight") then button:SetHighlightAtlas("RedButton-Highlight", "ADD") end
    else
        button:SetNormalTexture(ARROW)
        button:GetNormalTexture():SetRotation(collapsed and 0 or -math.pi / 2)
    end
end

local function LayoutSegments(r)
    local offset = 0
    for i, seg in ipairs(r.segs) do
        local w = (r.trackWidth or 0) * r.shown[i]
        if w >= 0.5 then
            seg:SetPoint("TOPLEFT", r.track, "TOPLEFT", offset, 0)
            seg:SetWidth(w)
            seg:Show()
        else
            seg:Hide()
        end
        offset = offset + w
    end
end

local function AnimateSegments(r, elapsed)
    local step, done = math.min(1, elapsed * 12), true
    for i = 1, #r.segs do
        local diff = r.goal[i] - r.shown[i]
        if math.abs(diff) < 0.003 then
            r.shown[i] = r.goal[i]
        else
            r.shown[i] = r.shown[i] + diff * step
            done = false
        end
    end
    LayoutSegments(r)
    if done then r:SetScript("OnUpdate", nil) end
end

local function SetSegments(r, total, ...)
    local left = total
    for i = 1, #r.segs do
        local part = math.min(select(i, ...), left)
        left = left - part
        r.goal[i] = total > 0 and part / total or 0
    end
    if not r:GetScript("OnUpdate") then r:SetScript("OnUpdate", AnimateSegments) end
end

local function QualityRGB(itemID)
    local quality = C_Item.GetItemQualityByID(itemID)
    if not quality then return 0.3, 0.3, 0.3 end
    local r, g, b = C_Item.GetItemQualityColor(quality)
    return r, g, b
end

local function FindInBags(itemID)
    if not (C_Container and C_Container.GetContainerItemID) then return nil end
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            if C_Container.GetContainerItemID(bag, slot) == itemID then return bag, slot end
        end
    end
end

local function TooltipFilled()
    return (GameTooltip:NumLines() or 0) > 0
end

local function SetItemTooltip(itemID)
    local bag, slot = FindInBags(itemID)
    if bag then
        GameTooltip:SetBagItem(bag, slot)
        if TooltipFilled() then return end
    end
    local _, link = C_Item.GetItemInfo(itemID)
    GameTooltip:SetHyperlink(link or ("item:" .. itemID))
    if TooltipFilled() then return end
    if GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(itemID)
        if TooltipFilled() then return end
    end
    GameTooltip:SetText(ItemName(itemID), QualityRGB(itemID))
end

local function TooltipLine(label, count, color)
    GameTooltip:AddDoubleLine(label, count, color[1], color[2], color[3], 1, 1, 1)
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

local function ToggleCollapsed()
    CraftNeedDB = CraftNeedDB or {}
    CraftNeedDB.collapsed = not CraftNeedDB.collapsed
    Refresh()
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

local function ApplyRowTheme(r, t)
    Paint(r.hover, t.hover)
    r.track:SetColorTexture(t.track[1], t.track[2], t.track[3], t.track[4])

    r.name:SetFontObject(Font(t.nameFont))
    r.status:SetFontObject(Font(t.numberFont))
    r.statusLabel:SetFontObject(Font(t.smallFont))
    r.statusLabel:SetTextColor(0.5, 0.5, 0.5)
    r.detail:SetFontObject(Font(t.smallFont))
    r.detail:SetTextColor(0.65, 0.65, 0.65)
    r.count:SetFontObject(Font(t.smallFont))
    r.count:SetTextColor(0.8, 0.8, 0.8)

    local slot = t.slot and HasAtlas(t.slot.bg) and HasAtlas(t.slot.frame) and t.slot
    r.slot = slot
    if slot then r.slotBg:SetAtlas(slot.bg) end
    r.slotBg:SetShown(slot)
    r.slotFrame:SetShown(slot)
    r.iconEdge:SetShown(not slot)
end

local function SetSlotQuality(r, itemID)
    local quality = C_Item.GetItemQualityByID(itemID)
    local getData = ColorManager and ColorManager.GetAtlasDataForProfessionsItemQuality
    local ok, data = false, nil
    if quality and getData then ok, data = pcall(getData, quality) end
    if ok and data and HasAtlas(data.atlas) then
        r.slotFrame:SetAtlas(data.atlas)
        local c = data.overrideColor
        r.slotFrame:SetVertexColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
    else
        r.slotFrame:SetAtlas(r.slot.frame)
        r.slotFrame:SetVertexColor(QualityRGB(itemID))
    end
end

local function GetRow(i)
    if rowsPool[i] then return rowsPool[i] end
    local r = CreateFrame("Button", nil, panel)
    r:SetHeight(ROW_H - 4)

    r.hover = r:CreateTexture(nil, "HIGHLIGHT")
    r.hover:SetAllPoints()

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON, ICON)
    r.icon:SetPoint("LEFT", 4, 1)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.iconEdge = r:CreateTexture(nil, "BORDER")
    r.iconEdge:SetPoint("TOPLEFT", r.icon, -1, 1)
    r.iconEdge:SetPoint("BOTTOMRIGHT", r.icon, 1, -1)
    r.slotBg = r:CreateTexture(nil, "BACKGROUND", nil, 2)
    r.slotBg:SetPoint("TOPLEFT", r.icon, -3, 3)
    r.slotBg:SetPoint("BOTTOMRIGHT", r.icon, 3, -3)
    r.slotFrame = r:CreateTexture(nil, "OVERLAY")
    r.slotFrame:SetPoint("TOPLEFT", r.icon, -4, 4)
    r.slotFrame:SetPoint("BOTTOMRIGHT", r.icon, 4, -4)

    r.status = r:CreateFontString(nil, "OVERLAY")
    r.status:SetJustifyH("RIGHT")

    r.statusLabel = r:CreateFontString(nil, "OVERLAY")
    r.statusLabel:SetPoint("BOTTOMRIGHT", r.status, "BOTTOMLEFT", -4, 1)

    r.detail = r:CreateFontString(nil, "OVERLAY")
    r.detail:SetPoint("TOPRIGHT", r.status, "BOTTOMRIGHT", 0, -3)
    r.detail:SetJustifyH("RIGHT")

    r.check = r:CreateTexture(nil, "OVERLAY")
    r.check:SetSize(14, 14)
    r.check:SetPoint("RIGHT", -8, 1)
    r.check:SetTexture(CHECK)

    r.count = r:CreateFontString(nil, "OVERLAY")
    r.count:SetPoint("TOPRIGHT", r, "TOPRIGHT", -STATUS_W, -6)
    r.count:SetJustifyH("RIGHT")

    r.name = r:CreateFontString(nil, "OVERLAY")
    r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, -1)
    r.name:SetPoint("RIGHT", r.count, "LEFT", -6, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)

    r.track = r:CreateTexture(nil, "BACKGROUND")
    r.track:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 8, -3)
    r.track:SetPoint("RIGHT", r, "RIGHT", -STATUS_W, 0)
    r.track:SetHeight(2)

    r.segs, r.shown, r.goal = {}, {}, {}
    for i, c in ipairs(SEGMENT_COLORS) do
        local seg = Solid(r, "ARTWORK", c[1], c[2], c[3], 1)
        seg:SetHeight(2)
        seg:Hide()
        r.segs[i], r.shown[i], r.goal[i] = seg, 0, 0
    end

    r:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.itemID)
        local x = self.data
        if x then
            GameTooltip:AddLine(" ")
            TooltipLine("Bags", x.bags, GREEN)
            if x.bank > 0 then TooltipLine("Bank", x.bank, BLUE) end
            if x.mail > 0 then TooltipLine("Mail", x.mail, YELLOW) end
            for _, alt in ipairs(x.alts or {}) do TooltipLine(alt.name, alt.count, PURPLE) end
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
        if self.itemID and IsModifiedClick("CHATLINK") then
            local _, link = C_Item.GetItemInfo(self.itemID)
            if link then ChatEdit_InsertLink(link) end
        end
    end)

    ApplyRowTheme(r, Theme())
    rowsPool[i] = r
    return r
end

local function ApplyTheme()
    local t = Theme()

    Paint(panel.bg, t.bg)
    panel.bg:ClearAllPoints()
    local inset = t.border and 3 or 0
    panel.bg:SetPoint("TOPLEFT", inset, -inset)
    panel.bg:SetPoint("BOTTOMRIGHT", -inset, inset)
    panel.accent:SetShown(t.accent)

    local iconX = PAD + (t.titleBar and 0 or CHEVRON_W)
    panel.icon:ClearAllPoints()
    panel.icon:SetPoint("TOPLEFT", iconX, -PAD)
    panel.iconEdge:ClearAllPoints()
    panel.iconEdge:SetPoint("TOPLEFT", iconX - 1, -PAD + 1)
    panel.toggle:SetShown(not t.titleBar)
    panel.titleToggle:SetShown(t.titleBar ~= nil)
    panel.titleToggle:SetHeight(t.titleBar or 1)
    local titleBar = t.titleBar or 0
    panel.header:ClearAllPoints()
    local side = t.side or 0
    panel.header:SetPoint("TOPLEFT", side, -titleBar)
    panel.header:SetPoint("TOPRIGHT", -side, -titleBar)
    panel.summary:SetJustifyH(t.titleBar and "CENTER" or "LEFT")

    if t.border and not panel.border and NineSliceUtil and NineSliceUtil.ApplyLayoutByName then
        local border = CreateFrame("Frame", nil, panel, "NineSlicePanelTemplate")
        border:SetAllPoints()
        border:SetFrameLevel(panel:GetFrameLevel())
        if pcall(NineSliceUtil.ApplyLayoutByName, border, t.border) then panel.border = border else border:Hide() end
    end
    if panel.border then panel.border:SetShown(t.border ~= nil) end

    Paint(panel.divider, t.divider)
    panel.divider:SetHeight(t.divider.height)

    local small = Font(t.smallFont)
    for _, label in ipairs({ panel.maxLabel, panel.planLabel, panel.planHint }) do
        label:SetFontObject(small)
        label:SetTextColor(0.5, 0.5, 0.5)
    end
    panel.auto.label:SetFontObject(small)
    panel.summary:SetFontObject(small)
    panel.summary:SetTextColor(0.8, 0.8, 0.8)

    for _, r in ipairs(rowsPool) do ApplyRowTheme(r, t) end
end

local function Build()
    panel = CreateFrame("Frame", "CraftNeedPanel", ProfessionsFrame)
    panel:SetPoint("TOPLEFT", ProfessionsFrame, "BOTTOMLEFT", 0, -3)
    panel:SetPoint("TOPRIGHT", ProfessionsFrame, "BOTTOMRIGHT", 0, -3)
    panel:SetHeight(100)
    panel:SetFrameStrata(ProfessionsFrame:GetFrameStrata())

    panel.bg = panel:CreateTexture(nil, "BACKGROUND")
    panel.accent = Solid(panel, "BORDER", GOLD[1], GOLD[2], GOLD[3], 0.8)
    panel.accent:SetPoint("TOPLEFT")
    panel.accent:SetPoint("TOPRIGHT")
    panel.accent:SetHeight(1)

    local fade = panel:CreateAnimationGroup()
    local alpha = fade:CreateAnimation("Alpha")
    alpha:SetFromAlpha(0)
    alpha:SetToAlpha(1)
    alpha:SetDuration(0.15)

    local header = CreateFrame("Frame", nil, panel)
    header:SetHeight(PAD * 2 + HEADER_ICON)
    panel.header = header

    panel.iconEdge = header:CreateTexture(nil, "BORDER")
    panel.iconEdge:SetSize(HEADER_ICON + 2, HEADER_ICON + 2)
    panel.icon = header:CreateTexture(nil, "ARTWORK")
    panel.icon:SetSize(HEADER_ICON, HEADER_ICON)
    panel.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    panel.title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", panel.icon, "TOPRIGHT", 10, -2)
    panel.title:SetJustifyH("LEFT")

    panel.sub = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.sub:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -5)
    panel.sub:SetJustifyH("LEFT")

    panel.max = header:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    panel.max:SetPoint("TOPRIGHT", -PAD - 4, -PAD + 2)
    panel.max:SetJustifyH("RIGHT")
    local maxLabel = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.maxLabel = maxLabel
    maxLabel:SetPoint("TOPRIGHT", panel.max, "BOTTOMRIGHT", 0, -1)
    maxLabel:SetText("can make")

    local plan = CreateFrame("Frame", nil, header)
    plan:SetSize(170, HEADER_ICON)
    plan:SetPoint("TOPRIGHT", -PAD - 90, -PAD)

    local auto = CreateFrame("Button", nil, plan)
    auto:SetSize(30, 16)
    auto:SetPoint("TOPRIGHT", 0, -2)
    auto.label = auto:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    auto.label:SetPoint("RIGHT")
    auto.label:SetText("auto")
    auto:SetScript("OnClick", function() SetTarget(nil) end)
    panel.auto = auto

    local nextButton = ArrowButton(plan, false)
    nextButton:SetPoint("RIGHT", auto, "LEFT", -10, 0)

    local box = CreateFrame("EditBox", nil, plan)
    box:SetSize(36, 16)
    box:SetPoint("RIGHT", nextButton, "LEFT", -2, 0)
    box:SetFontObject("GameFontHighlight")
    box:SetJustifyH("CENTER")
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(4)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus(); SetTarget(tonumber(self:GetText())) end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); Refresh() end)
    local underline = Solid(box, "BORDER", 1, 1, 1, 0.15)
    underline:SetPoint("BOTTOMLEFT", 4, -1)
    underline:SetPoint("BOTTOMRIGHT", -4, -1)
    underline:SetHeight(1)
    panel.box = box

    local prevButton = ArrowButton(plan, true)
    prevButton:SetPoint("RIGHT", box, "LEFT", -2, 0)

    local planLabel = plan:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.planLabel = planLabel
    planLabel:SetPoint("RIGHT", prevButton, "LEFT", -6, 0)
    planLabel:SetText("plan")

    local function Step(delta)
        local current = panel.res and panel.res.target or 0
        SetTarget(math.max(0, current + delta * (IsShiftKeyDown() and 5 or 1)))
    end
    nextButton:SetScript("OnClick", function() Step(1) end)
    prevButton:SetScript("OnClick", function() Step(-1) end)

    panel.planHint = plan:CreateFontString(nil, "OVERLAY")
    panel.planHint:SetPoint("BOTTOMRIGHT", 0, 0)
    panel.planHint:SetJustifyH("RIGHT")

    local toggle = CreateFrame("Button", nil, header)
    toggle:SetPoint("TOPLEFT")
    toggle:SetSize(PAD + CHEVRON_W, PAD * 2 + HEADER_ICON)
    panel.toggle = toggle
    panel.chevron = toggle:CreateTexture(nil, "ARTWORK")
    panel.chevron:SetSize(14, 14)
    panel.chevron:SetPoint("LEFT", PAD - 4, 0)
    panel.chevron:SetTexture(ARROW)
    panel.chevron:SetVertexColor(0.8, 0.8, 0.8)
    panel.chevron:SetAlpha(0.6)
    toggle:SetScript("OnEnter", function() panel.chevron:SetAlpha(1) end)
    toggle:SetScript("OnLeave", function() panel.chevron:SetAlpha(0.6) end)
    toggle:SetScript("OnClick", ToggleCollapsed)

    local recipeButton = CreateFrame("Button", nil, header)
    recipeButton:SetPoint("TOPLEFT", panel.icon, "TOPLEFT")
    recipeButton:SetPoint("BOTTOMLEFT", panel.icon, "BOTTOMLEFT")
    recipeButton:SetPoint("RIGHT", panel.title, "RIGHT")
    recipeButton:SetScript("OnEnter", function(self)
        local res = panel.res
        if not res then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if res.outputID then
            SetItemTooltip(res.outputID)
        else
            GameTooltip:SetSpellByID(res.recipeID)
        end
        GameTooltip:Show()
    end)
    recipeButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    recipeButton:SetScript("OnClick", function()
        local res = panel.res
        if not (res and IsModifiedClick("CHATLINK")) then return end
        local link = res.outputID and select(2, C_Item.GetItemInfo(res.outputID))
            or (C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(res.recipeID))
        if link then ChatEdit_InsertLink(link) end
    end)

    local titleToggle = CreateFrame("Button", nil, panel)
    titleToggle:SetPoint("TOPLEFT")
    titleToggle:SetPoint("TOPRIGHT")
    titleToggle:SetFrameLevel(panel:GetFrameLevel() + 5)
    titleToggle:SetScript("OnClick", ToggleCollapsed)
    panel.titleToggle = titleToggle

    local collapseButton = CreateFrame("Button", nil, titleToggle)
    collapseButton:SetSize(20, 20)
    collapseButton:SetPoint("RIGHT", -6, 0)
    collapseButton:SetScript("OnClick", ToggleCollapsed)
    panel.collapseButton = collapseButton

    panel.divider = header:CreateTexture(nil, "BORDER")
    panel.divider:SetPoint("TOPLEFT", PAD, -(PAD + HEADER_ICON + 8))
    panel.divider:SetPoint("TOPRIGHT", -PAD, -(PAD + HEADER_ICON + 8))

    panel.summary = panel:CreateFontString(nil, "OVERLAY")
    panel.summary:SetJustifyH("LEFT")

    panel:SetScript("OnShow", function(self)
        fade:Play()
        self:RegisterEvent("BAG_UPDATE_DELAYED")
        self:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    end)
    panel:SetScript("OnHide", function(self) self:UnregisterAllEvents() end)
    panel:SetScript("OnEvent", function(_, event, itemID, success)
        if event == "GET_ITEM_INFO_RECEIVED" and not (success and UsesItem(itemID)) then return end
        QueueRefresh()
    end)
    ApplyTheme()
    panel:Hide()
end

local function FillRow(r, res, x)
    r.itemID = x.id
    r.data = x
    r.icon:SetTexture(ItemIcon(x.id))
    if r.slot then
        SetSlotQuality(r, x.id)
    else
        r.iconEdge:SetColorTexture(QualityRGB(x.id))
    end
    r.name:SetText(ItemName(x.id))

    local isLimit = (x == res.limit) and not res.balanced
    r.name:SetTextColor(isLimit and ORANGE[1] or 1, isLimit and ORANGE[2] or 1, isLimit and ORANGE[3] or 1)

    if x.need > 0 then
        r.count:SetText(("%d / %d"):format(x.have, x.need))
    else
        r.count:SetText(("%d  (%d each)"):format(x.have, x.per))
    end
    SetSegments(r, x.need > 0 and x.need or x.have, x.bags, x.bank, x.mail, x.elsewhere - x.mail)
    if x.buy > 0 then
        r.track:SetColorTexture(RED[1], RED[2], RED[3], 0.25)
    else
        local track = Theme().track
        r.track:SetColorTexture(track[1], track[2], track[3], track[4])
    end

    if x.missing == 0 then
        r.status:Hide(); r.statusLabel:Hide(); r.detail:Hide(); r.check:Show()
        r:SetAlpha(0.5)
        return
    end

    local c = x.buy > 0 and RED or YELLOW
    r.status:SetText(x.buy > 0 and x.buy or x.missing)
    r.statusLabel:SetText(x.buy > 0 and "need" or "in mail/alts")
    r.status:SetTextColor(c[1], c[2], c[3])
    local detail = DetailText(res, x)
    r.detail:SetText(detail or "")
    r.status:ClearAllPoints()
    if detail then
        r.status:SetPoint("TOPRIGHT", -8, -5)
    else
        r.status:SetPoint("RIGHT", -8, 1)
    end
    r.status:Show(); r.statusLabel:Show(); r.detail:Show(); r.check:Hide()
    r:SetAlpha(1)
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
    panel.iconEdge:SetColorTexture(nr, ng, nb, 0.9)
    if res.balanced then
        panel.sub:SetText(res.max > 0 and "All reagents are evenly stocked." or "You have none of the reagents.")
        panel.sub:SetTextColor(0.6, 0.6, 0.6)
    else
        panel.sub:SetText(("Limited by  |T%d:14:14:0:0:64:64:5:59:5:59|t %s%s|r  (%d of %d per craft)"):format(
            ItemIcon(res.limit.id), Hex(ORANGE), ItemName(res.limit.id), res.limit.have, res.limit.per))
        panel.sub:SetTextColor(0.8, 0.8, 0.8)
    end

    local mc = res.max > 0 and GREEN or RED
    panel.max:SetText(res.max)
    panel.max:SetTextColor(mc[1], mc[2], mc[3])

    if not panel.box:HasFocus() then panel.box:SetText(res.target) end
    if res.manual then
        panel.auto.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
        panel.planHint:SetText("custom amount")
    else
        panel.auto.label:SetTextColor(0.4, 0.4, 0.4)
        panel.planHint:SetText(("auto: uses all %s"):format(ItemName(res.plenty.id)))
    end

    local theme = Theme()
    local titleBar = theme.titleBar or 0
    local collapsed = CraftNeedDB and CraftNeedDB.collapsed
    panel.chevron:SetRotation(collapsed and 0 or -math.pi / 2)
    if theme.titleBar then SetCollapseArt(panel.collapseButton, collapsed) end
    panel.summary:SetText(SummaryText(res))
    panel.summary:ClearAllPoints()
    if theme.titleBar then
        panel.summary:SetPoint("CENTER", panel, "TOP", 0, -titleBar / 2 - 1)
    end
    panel.summary:SetShown(theme.titleBar ~= nil or not collapsed)
    panel.divider:SetShown(not collapsed)

    if collapsed then
        for _, r in ipairs(rowsPool) do r:Hide() end
        panel:SetHeight(titleBar + PAD * 2 + HEADER_ICON)
        panel:Show()
        return
    end

    local left = PAD + (theme.side or 0)
    local width = panel:GetWidth() - left * 2
    local colW = (width - (COLS - 1) * COL_GAP) / COLS
    local top = titleBar + PAD + HEADER_ICON + 16
    for i, x in ipairs(res.rows) do
        local r = GetRow(i)
        local col, line = (i - 1) % COLS, math.floor((i - 1) / COLS)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", left + col * (colW + COL_GAP), -(top + line * ROW_H))
        r:SetWidth(colW)
        r.trackWidth = colW - (4 + ICON + 8) - STATUS_W
        FillRow(r, res, x)
        r:Show()
    end
    for i = #res.rows + 1, #rowsPool do rowsPool[i]:Hide() end

    local bottom = top + math.ceil(#res.rows / COLS) * ROW_H
    if theme.titleBar then
        panel:SetHeight(bottom + PAD - 2)
    else
        panel.summary:SetPoint("TOPLEFT", PAD, -(bottom + 4))
        panel:SetHeight(bottom + 4 + 14 + PAD - 2)
    end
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
    local themeArg = msg and msg:lower():match("^%s*theme%s*(%a*)")
    if themeArg then
        if THEMES[themeArg] then
            CraftNeedDB = CraftNeedDB or {}
            CraftNeedDB.theme = themeArg
            if panel then
                ApplyTheme()
                Refresh()
            end
        elseif themeArg ~= "" then
            print("|cff33ff99CraftNeed|r: unknown theme. Use /need theme blizzard or /need theme minimal.")
            return
        end
        print("|cff33ff99CraftNeed|r: theme " .. ThemeName())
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
