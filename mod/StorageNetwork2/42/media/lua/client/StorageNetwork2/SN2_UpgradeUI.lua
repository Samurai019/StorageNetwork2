require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"
require "StorageNetwork2/SN2_NetClient"
require "StorageNetwork2/SN2_UIState"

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

local SN2TopoListPanel = ISPanel:derive("SN2TopoListPanel")

function SN2TopoListPanel:new(x, y, w, h, parentWin)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.parentWin = parentWin
    o.backgroundColor = { r = 0.08, g = 0.10, b = 0.13, a = 0.96 }
    o.borderColor = { r = 0.28, g = 0.45, b = 0.62, a = 0.85 }
    o.scrollOffset = 0
    return o
end

function SN2TopoListPanel:prerender()
    ISPanel.prerender(self)
    local lines = self.parentWin.topoLines or {}
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local y = 6

    self:setStencilRect(2, 2, math.max(10, self.width - 4), math.max(10, self.height - 4))
    if #lines == 0 then
        self:drawText(uText("UI_SN2_NetEmptyDevices"), 10, y, 0.68, 0.72, 0.78, 1.0, UIFont.Small)
        self:clearStencilRect()
        return
    end

    local maxVisible = math.max(1, math.floor((self.height - 10) / rowH))
    self.scrollOffset = math.max(0, math.min(self.scrollOffset, math.max(0, #lines - maxVisible)))

    for i = self.scrollOffset + 1, math.min(#lines, self.scrollOffset + maxVisible) do
        local rec = lines[i]
        self:drawText(rec.text, 10, y, rec.r, rec.g, rec.b, 1.0, UIFont.Small)
        y = y + rowH
    end
    self:clearStencilRect()
end

function SN2TopoListPanel:onMouseWheel(del)
    local lines = self.parentWin.topoLines or {}
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local maxVisible = math.max(1, math.floor((self.height - 10) / rowH))
    local maxScroll = math.max(0, #lines - maxVisible)
    if del > 0 then
        self.scrollOffset = math.min(maxScroll, self.scrollOffset + 1)
    elseif del < 0 then
        self.scrollOffset = math.max(0, self.scrollOffset - 1)
    end
    return true
end

function SN2UpgradeWindow:new(x, y, width, height, playerNum, terminalObj)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = uText("UI_SN2_NetStatusTitle")
    o.playerNum = playerNum or 0
    o.terminalObj = terminalObj
    o.resizable = true
    o.minimumWidth = 420
    o.minimumHeight = 220
    o.summaryHealth = ""
    o.healthColor = { r = 0.45, g = 0.95, b = 0.55 }
    o.topoLines = {}
    return o
end

function SN2UpgradeWindow:createChildren()
    ISCollapsableWindow.createChildren(self)
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local y = self:titleBarHeight() + 12

    self.summaryY = y
    y = y + fontH + 10

    self.topoHeaderY = y
    y = y + fontH + 6

    local listH = (fontH + 6) * 8 + 14
    self.topoList = SN2TopoListPanel:new(pad, y, self.width - pad * 2, listH, self)
    self.topoList:initialise()
    self:addChild(self.topoList)
    local rh = self.resizable and self:resizeWidgetHeight() or 0
    local minNeededH = y + listH + pad + rh
    if self.height < minNeededH then
        self:setHeight(minNeededH)
    end
    self:layoutChildren()
    self:refreshStatus(self.terminalObj)
end

function SN2UpgradeWindow:layoutChildren()
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local y = self:titleBarHeight() + 12
    self.summaryY = y
    y = y + fontH + 10
    self.topoHeaderY = y
    y = y + fontH + 6
    local rh = self.resizable and self:resizeWidgetHeight() or 0
    if self.topoList then
        self.topoList:setX(pad)
        self.topoList:setY(y)
        self.topoList:setWidth(math.max(120, self.width - pad * 2))
        self.topoList:setHeight(math.max(80, self.height - y - pad - rh))
    end
end

function SN2UpgradeWindow:onResize()
    ISCollapsableWindow.onResize(self)
    self:layoutChildren()
end

function SN2UpgradeWindow:refreshStatus(terminalObj)
    if terminalObj then
        self.terminalObj = terminalObj
    end
    if not StorageNetwork2 or not self.terminalObj then return end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local reqToken = (self._statusReqToken or 0) + 1
        self._statusReqToken = reqToken
        local targetArgs = SN2Net.buildTargetArgs(self.terminalObj, nil)
        SN2Net.request("status", targetArgs, function(st)
            if SN2UpgradeWindow.instance ~= self or not self:getIsVisible() or self._statusReqToken ~= reqToken then
                return
            end
            self:applyStatusData(st)
        end)
        return
    end
    local st = StorageNetwork2.getNetworkStatus(self.terminalObj)
    self:applyStatusData(st)
end

function SN2UpgradeWindow:applyStatusData(st)
    if not st or not st.valid then return end

    local netId = tostring(st.networkId or "")
    if st.conflict then
        self.summaryHealth = uText("UI_SN2_NetHealthConflict", netId, math.floor(st.terminalCount or 2))
        self.healthColor = { r = 1.0, g = 0.28, b = 0.28 }
    elseif not st.powered then
        self.summaryHealth = uText("UI_SN2_NetHealthNoPower", netId)
        self.healthColor = { r = 0.72, g = 0.74, b = 0.78 }
    elseif st.overloaded then
        self.summaryHealth = uText("UI_SN2_NetHealthOverload", netId)
        self.healthColor = { r = 1.0, g = 0.42, b = 0.28 }
    else
        self.summaryHealth = uText("UI_SN2_NetHealthOnline", netId)
        self.healthColor = { r = 0.35, g = 0.98, b = 0.55 }
    end
    if st.remoteUnloaded then
        self.summaryHealth = self.summaryHealth .. " " .. uText("UI_SN2_WirelessCachedTag")
    end

    local crates = math.floor(st.crateCount or 0)
    local fridges = math.floor(st.fridgeCount or 0)
    local incins = math.floor(st.incineratorCount or 0)
    local benches = math.floor(st.workbenchCount or 0)
    local wirelessStations = math.floor(st.wirelessStationCount or 0)
    local maxBenches = math.floor(st.maxWorkbenches or (SN2_GetMaxWorkbenches and SN2_GetMaxWorkbenches()) or 1)
    local perBenchPct = math.floor(st.workbenchEfficiencyPercent or (SN2_GetWorkbenchEffPercent and SN2_GetWorkbenchEffPercent()) or 50)
    local effBenches = math.min(maxBenches, math.max(0, benches))
    local assistPct = 100 + effBenches * perBenchPct
    local delegatePct = effBenches * perBenchPct
    local cables = math.floor(st.cableCount or 0)

    self.topoLines = {
        { text = uText("UI_SN2_NetRowTerminal", math.floor(st.terminalCount or 1)), r = 0.72, g = 0.96, b = 0.88 },
        { text = uText("UI_SN2_NetRowCrate", crates, string.format("%.1f", st.normalMaxWeight or 0)), r = 0.85, g = 0.95, b = 0.82 },
        { text = uText("UI_SN2_NetRowFridge", fridges, string.format("%.1f", st.fridgeMaxWeight or 0)), r = 0.65, g = 0.90, b = 1.0 },
        { text = uText("UI_SN2_NetRowIncin", incins), r = 0.98, g = 0.78, b = 0.68 },
        { text = uText("UI_SN2_NetRowWorkbench", benches, tostring(assistPct) .. "%", tostring(delegatePct) .. "%"), r = 0.48, g = 0.96, b = 0.66 },
        { text = uText("UI_SN2_NetRowWirelessStation", wirelessStations), r = 0.44, g = 0.88, b = 1.0 },
        { text = uText("UI_SN2_NetRowCable", cables), r = 0.82, g = 0.84, b = 0.90 },
    }
    if st.hasBackupBattery then
        local bPct = math.floor((st.backupBatteryCharge or 0) * 100 + 0.5)
        local bName = (st.backupBatteryName and st.backupBatteryName ~= "") and st.backupBatteryName or uText("UI_SN2_TermBatteryFallbackName")
        local bState = st.usingBackupBattery and uText("UI_SN2_TermBatteryStateActive") or uText("UI_SN2_TermBatteryStateStandby")
        table.insert(self.topoLines, {
            text = uText("UI_SN2_NetRowBackupBattery", bName, tostring(bPct) .. "%", bState),
            r = 1.0, g = 0.86, b = 0.36
        })
    end

    local maxLineW = math.max(measureW(self.summaryHealth), measureW(uText("UI_SN2_NetDevicesHeader")))
    for _, line in ipairs(self.topoLines) do
        maxLineW = math.max(maxLineW, measureW(line.text) + 24)
    end
    local pad = 16
    local screenW = getCore():getScreenWidth()
    local targetW = math.min(math.max(460, maxLineW + pad * 2 + 12), screenW - 40)
    if targetW > self.width then
        self:setWidth(targetW)
    end
    self:layoutChildren()
end

function SN2UpgradeWindow:render()
    ISCollapsableWindow.render(self)
    local pad = 16
    local hc = self.healthColor or { r = 0.45, g = 0.95, b = 0.55 }

    self:drawText(self.summaryHealth or "", pad, self.summaryY, hc.r, hc.g, hc.b, 1.0, UIFont.Small)
    self:drawText(uText("UI_SN2_NetDevicesHeader"), pad, self.topoHeaderY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
end

function SN2UpgradeWindow:close()
    if SN2UIState and SN2UIState.saveWindowRect then
        SN2UIState.saveWindowRect("upgrade", self)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SN2UpgradeWindow.instance = nil
end

function SN2UpgradeWindow.openOrFocus(playerNum, terminalObj)
    if SN2UpgradeWindow.instance and SN2UpgradeWindow.instance:getIsVisible() then
        SN2UpgradeWindow.instance:refreshStatus(terminalObj)
        SN2UpgradeWindow.instance:bringToTop()
        return
    end
    local core = getCore()
    local defW = 480
    local defH = 230
    local defX = math.floor((core:getScreenWidth() - defW) / 2)
    local defY = math.floor((core:getScreenHeight() - defH) / 2)
    local x, y, w, h = defX, defY, defW, defH
    if SN2UIState and SN2UIState.restoreWindowRect then
        x, y, w, h = SN2UIState.restoreWindowRect("upgrade", defX, defY, defW, defH, 420, 220)
    end
    local win = SN2UpgradeWindow:new(x, y, w, h, playerNum, terminalObj)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    SN2UpgradeWindow.instance = win
end
