require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"

SN2UpgradeWindow = ISCollapsableWindow:derive("SN2UpgradeWindow")
SN2UpgradeWindow.instance = nil

local function uText(key, a1, a2, a3, a4)
    if a4 ~= nil then
        return getText(key, tostring(a1), tostring(a2), tostring(a3), tostring(a4))
    elseif a3 ~= nil then
        return getText(key, tostring(a1), tostring(a2), tostring(a3))
    elseif a2 ~= nil then
        return getText(key, tostring(a1), tostring(a2))
    elseif a1 ~= nil then
        return getText(key, tostring(a1))
    else
        return getText(key)
    end
end

local function measureW(text)
    return getTextManager():MeasureStringX(UIFont.Small, tostring(text or ""))
end

local SN2RecordListPanel = ISPanel:derive("SN2RecordListPanel")

function SN2RecordListPanel:new(x, y, w, h, parentWin)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.parentWin = parentWin
    o.backgroundColor = { r = 0.08, g = 0.10, b = 0.13, a = 0.96 }
    o.borderColor = { r = 0.28, g = 0.45, b = 0.62, a = 0.85 }
    o.scrollOffset = 0
    return o
end

function SN2RecordListPanel:prerender()
    ISPanel.prerender(self)
    local records = self.parentWin.recordLines or {}
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local y = 6

    if #records == 0 then
        self:drawText(uText("UI_SN2_UpgRecordsEmpty"), 10, y, 0.68, 0.72, 0.78, 1.0, UIFont.Small)
        return
    end

    local maxVisible = math.max(1, math.floor((self.height - 10) / rowH))
    self.scrollOffset = math.max(0, math.min(self.scrollOffset, math.max(0, #records - maxVisible)))

    for i = self.scrollOffset + 1, math.min(#records, self.scrollOffset + maxVisible) do
        local rec = records[i]
        self:drawText(rec.text, 10, y, rec.r, rec.g, rec.b, 1.0, UIFont.Small)
        y = y + rowH
    end
end

function SN2RecordListPanel:onMouseWheel(del)
    local records = self.parentWin.recordLines or {}
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local maxVisible = math.max(1, math.floor((self.height - 10) / rowH))
    local maxScroll = math.max(0, #records - maxVisible)
    if del > 0 then
        self.scrollOffset = math.min(maxScroll, self.scrollOffset + 1)
    elseif del < 0 then
        self.scrollOffset = math.max(0, self.scrollOffset - 1)
    end
    return true
end

function SN2UpgradeWindow:new(x, y, width, height, playerNum)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = uText("UI_SN2_UpgradeTitle")
    o.playerNum = playerNum or 0
    o.resizable = false
    o.summaryNormal = ""
    o.summaryFridge = ""
    o.summaryTrash = ""
    o.recordLines = {}
    return o
end

function SN2UpgradeWindow:createChildren()
    ISCollapsableWindow.createChildren(self)
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local y = self:titleBarHeight() + 12

    -- Measure guide lines to guarantee window is wide enough
    local guide1 = uText("UI_SN2_UpgGuide1")
    local guide2 = uText("UI_SN2_UpgGuide2")
    local guide3 = uText("UI_SN2_UpgGuide3")
    local neededW = math.max(500, measureW(guide1) + pad * 2 + 12, measureW(guide2) + pad * 2 + 12, measureW(guide3) + pad * 2 + 12)
    local screenW = getCore():getScreenWidth()
    self:setWidth(math.min(neededW, screenW - 40))

    -- Top: Current capacity & module summary
    self.summaryY = y
    y = y + (fontH + 6) * 3 + 10

    -- Middle: Absorbed furniture list
    self.recordsHeaderY = y
    y = y + fontH + 6
    local listH = (fontH + 6) * 7 + 12
    self.recordList = SN2RecordListPanel:new(pad, y, self.width - pad * 2, listH, self)
    self.recordList:initialise()
    self:addChild(self.recordList)
    y = y + listH + 12

    -- Bottom: Upgrade & unlock guide
    self.guideHeaderY = y
    y = y + fontH + 6
    self.guideStartY = y
    y = y + (fontH + 5) * 3 + 12

    self:setHeight(y)
    self:refreshStatus()
end

function SN2UpgradeWindow:refreshStatus()
    if not StorageNetwork2 then return end
    local st = StorageNetwork2.getUpgradeStatus()
    if not st then return end

    self.summaryNormal = uText(
        "UI_SN2_UpgSummaryNormal",
        string.format("%.2f", st.normalCurrentWeight or 0),
        string.format("%.1f", st.normalMaxWeight or 100),
        string.format("%.0f", st.normalBaseWeight or 100),
        string.format("%.1f", st.normalBonusWeight or 0)
    )

    local fridgeMax = st.fridgeMaxWeight or 0
    if fridgeMax > 0 then
        local f = st.fridgeFactor
        if f == nil then f = 0.2 end
        local effKey
        if f <= 0.0001 then
            effKey = "UI_SN2_FridgeEff_NoDecay"
        elseif f <= 0.05 then
            effKey = "UI_SN2_FridgeEff_VeryHigh"
        elseif f <= 0.12 then
            effKey = "UI_SN2_FridgeEff_High"
        elseif f <= 0.22 then
            effKey = "UI_SN2_FridgeEff_Normal"
        elseif f <= 0.32 then
            effKey = "UI_SN2_FridgeEff_Low"
        else
            effKey = "UI_SN2_FridgeEff_VeryLow"
        end
        self.summaryFridge = uText(
            "UI_SN2_UpgSummaryFridgeOn",
            string.format("%.2f", st.fridgeCurrentWeight or 0),
            string.format("%.1f", fridgeMax),
            uText(effKey)
        )
    else
        self.summaryFridge = uText("UI_SN2_UpgSummaryFridgeOff")
    end

    if st.hasTrash then
        self.summaryTrash = uText("UI_SN2_UpgSummaryTrashOn")
    else
        self.summaryTrash = uText("UI_SN2_UpgSummaryTrashOff")
    end

    self.recordLines = {}
    if st.records then
        local idx = 1
        while st.records[idx] ~= nil do
            local r = st.records[idx]
            local line, cr, cg, cb
            if r.kind == "FRIDGE" then
                line = uText("UI_SN2_UpgRecFridge", r.name, math.floor(r.count or 1), string.format("%.1f", r.totalBonus or 0))
                cr, cg, cb = 0.65, 0.90, 1.0
            elseif r.kind == "TRASH" then
                line = uText("UI_SN2_UpgRecTrash", r.name, math.floor(r.count or 1))
                cr, cg, cb = 0.98, 0.72, 0.70
            else
                line = uText("UI_SN2_UpgRecNormal", r.name, math.floor(r.count or 1), string.format("%.1f", r.totalBonus or 0))
                cr, cg, cb = 0.85, 0.95, 0.82
            end
            table.insert(self.recordLines, { text = line, r = cr, g = cg, b = cb })
            idx = idx + 1
        end
    end
end

function SN2UpgradeWindow:render()
    ISCollapsableWindow.render(self)
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local lineStep = fontH + 6

    self:drawText(self.summaryNormal or "", pad, self.summaryY, 0.85, 0.95, 0.85, 1.0, UIFont.Small)
    self:drawText(self.summaryFridge or "", pad, self.summaryY + lineStep, 0.68, 0.90, 1.0, 1.0, UIFont.Small)
    self:drawText(self.summaryTrash or "", pad, self.summaryY + lineStep * 2, 0.95, 0.82, 0.78, 1.0, UIFont.Small)

    self:drawText(uText("UI_SN2_UpgRecordsHeader"), pad, self.recordsHeaderY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)

    self:drawText(uText("UI_SN2_UpgGuideHeader"), pad, self.guideHeaderY, 1.0, 0.90, 0.55, 1.0, UIFont.Small)
    local gStep = fontH + 5
    self:drawText(uText("UI_SN2_UpgGuide1"), pad, self.guideStartY, 0.84, 0.88, 0.92, 1.0, UIFont.Small)
    self:drawText(uText("UI_SN2_UpgGuide2"), pad, self.guideStartY + gStep, 0.74, 0.88, 0.98, 1.0, UIFont.Small)
    self:drawText(uText("UI_SN2_UpgGuide3"), pad, self.guideStartY + gStep * 2, 0.92, 0.82, 0.80, 1.0, UIFont.Small)
end

function SN2UpgradeWindow:close()
    self:setVisible(false)
    self:removeFromUIManager()
    SN2UpgradeWindow.instance = nil
end

function SN2UpgradeWindow.openOrFocus(playerNum)
    if SN2UpgradeWindow.instance and SN2UpgradeWindow.instance:getIsVisible() then
        SN2UpgradeWindow.instance:refreshStatus()
        SN2UpgradeWindow.instance:bringToTop()
        return
    end
    local core = getCore()
    local w = 520
    local h = 420
    local x = math.floor((core:getScreenWidth() - w) / 2)
    local y = math.floor((core:getScreenHeight() - h) / 2)
    local win = SN2UpgradeWindow:new(x, y, w, h, playerNum)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    SN2UpgradeWindow.instance = win
end
