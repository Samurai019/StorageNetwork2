require "ISUI/ISCollapsableWindow"
require "ISUI/ISButton"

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

function SN2UpgradeWindow:new(x, y, width, height, playerNum, terminalWin)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = uText("UI_SN2_UpgradeTitle")
    o.playerNum = playerNum or 0
    o.terminalWin = terminalWin
    o.resizable = false
    o.feedback = ""
    o.capStatusLine = ""
    o.preserveStatusLine = ""
    o.trashStatusLine = ""
    o.preserveLevel = 0
    return o
end

function SN2UpgradeWindow:createChildren()
    ISCollapsableWindow.createChildren(self)
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local btnH = math.max(28, fontH + 10)
    local y = self:titleBarHeight() + 14

    -- Section 1: Capacity Upgrade (5 tiers)
    self.sec1Y = y
    y = y + fontH * 2 + 12
    self.capBtn = ISButton:new(pad, y, self.width - pad * 2, btnH, "", self, SN2UpgradeWindow.onUpgradeCap)
    self.capBtn:initialise()
    self:addChild(self.capBtn)
    y = y + btnH + 20

    -- Section 2: Preservation Module (Lv.1 Fridge -> Lv.2 Freezer)
    self.sec2Y = y
    y = y + fontH * 2 + 12
    self.preserveBtn = ISButton:new(pad, y, self.width - pad * 2, btnH, "", self, SN2UpgradeWindow.onUpgradePreserve)
    self.preserveBtn:initialise()
    self:addChild(self.preserveBtn)
    y = y + btnH + 20

    -- Section 3: Trash Module (Delete items inside terminal)
    self.sec3Y = y
    y = y + fontH * 2 + 12
    self.trashBtn = ISButton:new(pad, y, self.width - pad * 2, btnH, "", self, SN2UpgradeWindow.onInstallTrash)
    self.trashBtn:initialise()
    self:addChild(self.trashBtn)
    y = y + btnH + 16

    self.feedbackY = y
    self:setHeight(y + fontH + 18)
    self:refreshStatus()
end

function SN2UpgradeWindow:refreshStatus()
    if not StorageNetwork2 then return end
    local st = StorageNetwork2.getUpgradeStatus()
    if not st then return end

    local tier = math.floor(st.weightTier or 0) + 1
    local maxTier = math.floor(st.maxTier or 4) + 1
    local curW = string.format("%.2f", st.currentWeight or 0)
    local maxW = string.format("%.0f", st.maxWeight or 100)
    local nextW = st.nextMaxWeight or -1

    self.capStatusLine = uText("UI_SN2_UpgradeCapStatus", tier, maxTier, curW, maxW)
    if nextW > 0 then
        self.capBtn:setTitle(uText("UI_SN2_UpgradeCapBtn", string.format("%.0f", nextW)))
        self.capBtn:setEnable(true)
    else
        self.capBtn:setTitle(uText("UI_SN2_UpgradeCapMax"))
        self.capBtn:setEnable(false)
    end

    if st.hasFreezer then
        self.preserveLevel = 2
        self.preserveStatusLine = uText("UI_SN2_UpgradePreserveLv2")
        self.preserveBtn:setTitle(uText("UI_SN2_UpgradePreserveMax"))
        self.preserveBtn:setEnable(false)
    elseif st.hasFridge then
        self.preserveLevel = 1
        self.preserveStatusLine = uText("UI_SN2_UpgradePreserveLv1", string.format("%.2f", st.fridgeFactor or 0.2))
        self.preserveBtn:setTitle(uText("UI_SN2_UpgradePreserveBtn2"))
        self.preserveBtn:setEnable(true)
    else
        self.preserveLevel = 0
        self.preserveStatusLine = uText("UI_SN2_UpgradePreserveLv0")
        self.preserveBtn:setTitle(uText("UI_SN2_UpgradePreserveBtn1"))
        self.preserveBtn:setEnable(true)
    end

    if st.hasTrash then
        self.trashStatusLine = uText("UI_SN2_UpgradeTrashStatusOn")
        self.trashBtn:setTitle(uText("UI_SN2_Installed"))
        self.trashBtn:setEnable(false)
    else
        self.trashStatusLine = uText("UI_SN2_UpgradeTrashStatusOff")
        self.trashBtn:setTitle(uText("UI_SN2_UpgradeTrashBtn"))
        self.trashBtn:setEnable(true)
    end

    if self.terminalWin and self.terminalWin:getIsVisible() then
        self.terminalWin:refreshData()
    end
end

function SN2UpgradeWindow:handleUpgradeResult(res)
    if not res then return end
    if res.ok then
        self.feedback = uText("UI_SN2_UpgradeSuccess")
    elseif res.reason == "NO_MATERIAL" then
        self.feedback = uText("UI_SN2_UpgradeNoMaterial")
    end
    self:refreshStatus()
end

function SN2UpgradeWindow:onUpgradeCap()
    local player = getSpecificPlayer(self.playerNum)
    if not player or not StorageNetwork2 then return end
    self:handleUpgradeResult(StorageNetwork2.upgradeWeightCapacity(player))
end

function SN2UpgradeWindow:onUpgradePreserve()
    local player = getSpecificPlayer(self.playerNum)
    if not player or not StorageNetwork2 then return end
    if self.preserveLevel == 0 then
        self:handleUpgradeResult(StorageNetwork2.installFridgeModule(player))
    elseif self.preserveLevel == 1 then
        self:handleUpgradeResult(StorageNetwork2.installFreezerModule(player))
    end
end

function SN2UpgradeWindow:onInstallTrash()
    local player = getSpecificPlayer(self.playerNum)
    if not player or not StorageNetwork2 then return end
    self:handleUpgradeResult(StorageNetwork2.installTrashModule(player))
end

function SN2UpgradeWindow:render()
    ISCollapsableWindow.render(self)
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)

    self:drawText(uText("UI_SN2_UpgradeCapHeader"), pad, self.sec1Y, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    self:drawText(self.capStatusLine or "", pad, self.sec1Y + fontH + 4, 0.90, 0.95, 0.85, 1.0, UIFont.Small)

    self:drawText(uText("UI_SN2_UpgradePreserveHeader"), pad, self.sec2Y, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    self:drawText(self.preserveStatusLine or "", pad, self.sec2Y + fontH + 4, 0.75, 0.93, 1.0, 1.0, UIFont.Small)

    self:drawText(uText("UI_SN2_UpgradeTrashHeader"), pad, self.sec3Y, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    self:drawText(self.trashStatusLine or "", pad, self.sec3Y + fontH + 4, 0.95, 0.78, 0.75, 1.0, UIFont.Small)

    if self.feedback and self.feedback ~= "" then
        self:drawText(self.feedback, pad, self.feedbackY, 1.0, 0.88, 0.45, 1.0, UIFont.Small)
    end
end

function SN2UpgradeWindow:close()
    self:setVisible(false)
    self:removeFromUIManager()
    SN2UpgradeWindow.instance = nil
end

function SN2UpgradeWindow.openOrFocus(playerNum, terminalWin)
    if SN2UpgradeWindow.instance and SN2UpgradeWindow.instance:getIsVisible() then
        SN2UpgradeWindow.instance:refreshStatus()
        SN2UpgradeWindow.instance:bringToTop()
        return
    end
    local core = getCore()
    local w = 440
    local h = 260
    local x = math.floor((core:getScreenWidth() - w) / 2)
    local y = math.floor((core:getScreenHeight() - h) / 2)
    local win = SN2UpgradeWindow:new(x, y, w, h, playerNum, terminalWin)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    SN2UpgradeWindow.instance = win
end
