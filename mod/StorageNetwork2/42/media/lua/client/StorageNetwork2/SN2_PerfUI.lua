require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"
require "ISUI/ISButton"
require "StorageNetwork2/SN2_UIState"

SN2Perf = SN2Perf or {}
SN2Perf.enabled = false
SN2Perf.buckets = SN2Perf.buckets or {}
SN2Perf.peaks = SN2Perf.peaks or {}

function SN2Perf.record(key, elapsedMs)
    if not SN2Perf.enabled or not key then return end
    local ms = math.max(0.0, tonumber(elapsedMs) or 0.0)
    local b = SN2Perf.buckets[key]
    if not b then
        b = { count = 0, totalMs = 0.0, maxMs = 0.0 }
        SN2Perf.buckets[key] = b
    end
    b.count = b.count + 1
    b.totalMs = b.totalMs + ms
    if ms > b.maxMs then
        b.maxMs = ms
    end
    local prevPeak = SN2Perf.peaks[key] or 0.0
    if ms > prevPeak then
        SN2Perf.peaks[key] = ms
    end
end

function SN2Perf.reset()
    SN2Perf.buckets = {}
    SN2Perf.peaks = {}
    if StorageNetwork2 and StorageNetwork2.resetPerfMonitor then
        StorageNetwork2.resetPerfMonitor()
    end
end

function SN2Perf.pollLua()
    local cur = SN2Perf.buckets
    local peaks = SN2Perf.peaks
    SN2Perf.buckets = {}
    return cur, peaks
end

local function pText(key, a1, a2, a3, a4)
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

local function fitTextToWidth(text, maxPx)
    local s = tostring(text or "")
    if maxPx <= 12 or measureW(s) <= maxPx then
        return s
    end
    local ellipsis = "..."
    local ellW = measureW(ellipsis)
    local target = maxPx - ellW
    if target <= 0 then return ellipsis end

    local chars = {}
    local i = 1
    local len = #s
    while i <= len do
        local b = string.byte(s, i)
        local step = 1
        if b >= 240 then step = 4
        elseif b >= 224 then step = 3
        elseif b >= 192 then step = 2
        end
        table.insert(chars, string.sub(s, i, i + step - 1))
        i = i + step
    end

    local lo, hi = 1, #chars
    local best = 0
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local cand = table.concat(chars, "", 1, mid)
        if measureW(cand) <= target then
            best = mid
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    if best <= 0 then return ellipsis end
    return table.concat(chars, "", 1, best) .. ellipsis
end

local SN2PerfListPanel = ISPanel:derive("SN2PerfListPanel")

function SN2PerfListPanel:new(x, y, w, h, parentWin)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.parentWin = parentWin
    o.backgroundColor = { r = 0.08, g = 0.10, b = 0.13, a = 0.96 }
    o.borderColor = { r = 0.28, g = 0.45, b = 0.62, a = 0.85 }
    o.scrollOffset = 0
    return o
end

function SN2PerfListPanel:onMouseWheel(del)
    local rows = self.parentWin.rows or {}
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local maxVisible = math.max(1, math.floor((self.height - 14 - rowH) / rowH))
    local maxScroll = math.max(0, #rows - maxVisible)
    if del > 0 then
        self.scrollOffset = math.min(maxScroll, self.scrollOffset + 1)
    elseif del < 0 then
        self.scrollOffset = math.max(0, self.scrollOffset - 1)
    end
    return true
end

function SN2PerfListPanel:prerender()
    ISPanel.prerender(self)
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = fontH + 6
    local y = 8

    local colLabel = 10
    local colRate = math.floor(self.width * 0.35)
    local colWindow = math.floor(self.width * 0.67)
    local colPeak = math.floor(self.width * 0.83)

    local wLabel = math.max(24, colRate - colLabel - 8)
    local wRate = math.max(24, colWindow - colRate - 8)
    local wWindow = math.max(24, colPeak - colWindow - 8)
    local wPeak = math.max(24, self.width - colPeak - 8)

    self:drawText(fitTextToWidth(pText("UI_SN2_PerfColMetric"), wLabel), colLabel, y, 0.72, 0.86, 0.98, 1.0, UIFont.Small)
    self:drawText(fitTextToWidth(pText("UI_SN2_PerfColRate"), wRate), colRate, y, 0.72, 0.86, 0.98, 1.0, UIFont.Small)
    self:drawText(fitTextToWidth(pText("UI_SN2_PerfColTotal"), wWindow), colWindow, y, 0.72, 0.86, 0.98, 1.0, UIFont.Small)
    self:drawText(fitTextToWidth(pText("UI_SN2_PerfColPeak"), wPeak), colPeak, y, 0.72, 0.86, 0.98, 1.0, UIFont.Small)
    y = y + rowH

    self:drawRect(8, y - 3, self.width - 16, 1, 0.55, 0.28, 0.45, 0.62)

    local rows = self.parentWin.rows or {}
    local maxVisible = math.max(1, math.floor((self.height - 14 - rowH) / rowH))
    self.scrollOffset = math.max(0, math.min(self.scrollOffset, math.max(0, #rows - maxVisible)))

    local lastIdx = math.min(#rows, self.scrollOffset + maxVisible)
    for i = self.scrollOffset + 1, lastIdx do
        local r = rows[i]
        local c = r.color or { 0.86, 0.90, 0.94 }
        self:drawText(fitTextToWidth(r.label, wLabel), colLabel, y, c[1], c[2], c[3], 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(r.rateStr, wRate), colRate, y, c[1], c[2], c[3], 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(r.totalStr, wWindow), colWindow, y, c[1], c[2], c[3], 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(r.peakStr, wPeak), colPeak, y, c[1], c[2], c[3], 1.0, UIFont.Small)
        y = y + rowH
    end
end

SN2PerfWindow = ISCollapsableWindow:derive("SN2PerfWindow")
SN2PerfWindow.instance = nil

function SN2PerfWindow:new(x, y, width, height, playerNum)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = pText("UI_SN2_PerfTitle")
    o.playerNum = playerNum or 0
    o.resizable = true
    o.minimumWidth = 560
    o.minimumHeight = 280
    o.frameCount = 0
    o.lastSampleMs = getTimestampMs()
    o.summaryLine = pText("UI_SN2_PerfWaiting")
    o.summaryColor = { r = 0.45, g = 0.95, b = 0.55 }
    o.statusTip = pText("UI_SN2_PerfTipIdle")
    o.rows = {}
    o.lastDumpText = ""
    return o
end

function SN2PerfWindow:createChildren()
    ISCollapsableWindow.createChildren(self)

    self.listPanel = SN2PerfListPanel:new(14, 48, self.width - 28, 220, self)
    self.listPanel:initialise()
    self:addChild(self.listPanel)

    self.resetBtn = ISButton:new(14, 300, 110, 26, pText("UI_SN2_PerfReset"), self, SN2PerfWindow.onResetPeaks)
    self.resetBtn:initialise()
    self:addChild(self.resetBtn)

    self.dumpBtn = ISButton:new(134, 300, 126, 26, pText("UI_SN2_PerfDumpLog"), self, SN2PerfWindow.onDumpLog)
    self.dumpBtn:initialise()
    self:addChild(self.dumpBtn)

    self:layoutChildren()

    SN2Perf.enabled = true
    SN2Perf.buckets = {}
    if StorageNetwork2 and StorageNetwork2.setPerfMonitorEnabled then
        StorageNetwork2.setPerfMonitorEnabled(true)
    end
    self.frameCount = 0
    self.lastSampleMs = getTimestampMs()
    self:sampleNow(true)
end

function SN2PerfWindow:layoutChildren()
    local pad = 14
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local ctrlH = math.max(24, fontH + 8)
    local rh = self.resizable and self:resizeWidgetHeight() or 0

    local topY = self:titleBarHeight() + 10
    self.summaryY = topY

    local btnY = self.height - rh - ctrlH - 10
    self.tipY = btnY - fontH - 8

    local listY = self.summaryY + fontH + 10
    local listH = math.max(60, self.tipY - listY - 8)

    if self.listPanel then
        self.listPanel:setX(pad)
        self.listPanel:setY(listY)
        self.listPanel:setWidth(math.max(200, self.width - pad * 2))
        self.listPanel:setHeight(listH)
    end

    local resetW = math.max(100, measureW(pText("UI_SN2_PerfReset")) + 20)
    local dumpW = math.max(110, measureW(pText("UI_SN2_PerfDumpLog")) + 20)
    if self.resetBtn then
        self.resetBtn:setX(pad)
        self.resetBtn:setY(btnY)
        self.resetBtn:setWidth(resetW)
        self.resetBtn:setHeight(ctrlH)
    end
    if self.dumpBtn then
        self.dumpBtn:setX(pad + resetW + 10)
        self.dumpBtn:setY(btnY)
        self.dumpBtn:setWidth(dumpW)
        self.dumpBtn:setHeight(ctrlH)
    end
end

function SN2PerfWindow:onResize()
    ISCollapsableWindow.onResize(self)
    if self.width < (self.minimumWidth or 560) then
        self:setWidth(self.minimumWidth or 560)
    end
    if self.height < (self.minimumHeight or 280) then
        self:setHeight(self.minimumHeight or 280)
    end
    self:layoutChildren()
end

local function formatCountRate(count, winSec)
    local perSec = (count or 0) / math.max(0.05, winSec)
    if perSec >= 100 then
        return string.format("%.0f/s", perSec)
    elseif perSec >= 10 then
        return string.format("%.1f/s", perSec)
    elseif perSec > 0 then
        return string.format("%.2f/s", perSec)
    end
    return "0/s"
end

function SN2PerfWindow:sampleNow(initial)
    local now = getTimestampMs()
    local dtMs = math.max(1, now - (self.lastSampleMs or now))
    local fps = initial and 0 or math.floor((self.frameCount * 1000 / dtMs) + 0.5)
    self.frameCount = 0
    self.lastSampleMs = now

    local speedLabel = "1"
    local sc = UIManager and UIManager.getSpeedControls and UIManager.getSpeedControls() or nil
    if sc and sc.getCurrentGameSpeed then
        local sp = math.floor(tonumber(sc:getCurrentGameSpeed()) or 1)
        speedLabel = tostring(sp)
    elseif GameTime and GameTime.getInstance then
        local gt = GameTime:getInstance()
        if gt and gt.getTrueMultiplier then
            speedLabel = string.format("%.0f", tonumber(gt:getTrueMultiplier()) or 1.0)
        end
    end

    local snap = (StorageNetwork2 and StorageNetwork2.pollPerfSnapshot) and StorageNetwork2.pollPerfSnapshot() or nil
    local luaBuckets, luaPeaks = SN2Perf.pollLua()

    local winMs = (snap and tonumber(snap.windowMs)) or dtMs
    if winMs < 1 then winMs = 1 end
    local winSec = winMs / 1000.0
    local jMetrics = (snap and snap.metrics) or {}

    local function getJava(key)
        local m = jMetrics[key]
        if not m then
            return 0, 0.0, 0.0
        end
        return math.floor(m.count or 0), tonumber(m.totalMs) or 0.0, tonumber(m.peakMs) or 0.0
    end

    local function getLua(key)
        local m = luaBuckets[key]
        local pk = tonumber(luaPeaks[key]) or 0.0
        if not m then
            return 0, 0.0, pk
        end
        return math.floor(m.count or 0), tonumber(m.totalMs) or 0.0, pk
    end

    local bfsCnt, bfsMs, bfsPk = getJava("bfsScan")
    local hitCnt = getJava("bfsCacheHit")
    local ledCnt, ledMs, ledPk = getJava("ledPulse")
    local ovlCnt = getJava("ledOverlay")
    local wbCnt, wbMs, wbPk = getJava("workbenchAnim")
    local depCnt, depMs, depPk = getJava("deposit")
    local wdCnt, wdMs, wdPk = getJava("withdraw")
    local qryCnt, qryMs, qryPk = getJava("query")
    local savCnt, savMs, savPk = getJava("diskSave")
    local uiRefCnt, uiRefMs, uiRefPk = getLua("uiRefresh")
    local uiResCnt, uiResMs, uiResPk = getLua("uiResize")
    local trfCnt, trfMs, trfPk = getLua("transferPerform")

    -- uiResize wraps uiRefresh; transferPerform wraps deposit/withdraw, so sum non-overlapping Lua UI + Java totals
    local totalJavaMs = (snap and tonumber(snap.totalJavaMs)) or (ledMs + wbMs + depMs + wdMs + qryMs + savMs)
    local totalSn2Ms = totalJavaMs + uiRefMs
    local pct = math.min(999.9, (totalSn2Ms / winMs) * 100.0)

    if pct >= 15.0 then
        self.summaryColor = { r = 1.0, g = 0.34, b = 0.34 }
    elseif pct >= 5.0 then
        self.summaryColor = { r = 1.0, g = 0.84, b = 0.32 }
    else
        self.summaryColor = { r = 0.42, g = 0.96, b = 0.56 }
    end

    local fpsText = initial and "--" or tostring(fps)
    self.summaryLine = pText(
        "UI_SN2_PerfSummary",
        fpsText,
        speedLabel,
        string.format("%.2f", totalSn2Ms),
        string.format("%.1f%%", pct)
    )

    local function makeRow(labelKey, cnt, ms, pk, extraRateSuffix, highlightMs)
        local c = { 0.84, 0.90, 0.94 }
        if (ms or 0) >= (highlightMs or 15.0) or (pk or 0) >= 20.0 then
            c = { 1.0, 0.62, 0.34 }
        elseif cnt > 0 then
            c = { 0.55, 0.95, 0.72 }
        end
        local rateStr = formatCountRate(cnt, winSec)
        if extraRateSuffix then
            rateStr = rateStr .. " " .. extraRateSuffix
        end
        return {
            label = pText(labelKey),
            rateStr = rateStr,
            totalStr = string.format("%.2f ms", ms or 0.0),
            peakStr = string.format("%.2f ms", pk or 0.0),
            color = c,
        }
    end

    local hitSuffix = pText("UI_SN2_PerfHitSuffix", formatCountRate(hitCnt, winSec))
    local ovlSuffix = pText("UI_SN2_PerfDrawSuffix", formatCountRate(ovlCnt, winSec))

    self.rows = {
        makeRow("UI_SN2_PerfRowBfs", bfsCnt, bfsMs, bfsPk, hitSuffix, 8.0),
        makeRow("UI_SN2_PerfRowLed", ledCnt, ledMs, ledPk, ovlSuffix, 8.0),
        makeRow("UI_SN2_PerfRowWorkbench", wbCnt, wbMs, wbPk, nil, 8.0),
        makeRow("UI_SN2_PerfRowDeposit", depCnt, depMs, depPk, nil, 12.0),
        makeRow("UI_SN2_PerfRowWithdraw", wdCnt, wdMs, wdPk, nil, 12.0),
        makeRow("UI_SN2_PerfRowQuery", qryCnt, qryMs, qryPk, nil, 12.0),
        makeRow("UI_SN2_PerfRowSave", savCnt, savMs, savPk, nil, 15.0),
        makeRow("UI_SN2_PerfRowUiRefresh", uiRefCnt, uiRefMs, uiRefPk, nil, 12.0),
        makeRow("UI_SN2_PerfRowUiResize", uiResCnt, uiResMs, uiResPk, nil, 12.0),
        makeRow("UI_SN2_PerfRowTransfer", trfCnt, trfMs, trfPk, nil, 15.0),
    }

    local parts = { self.summaryLine }
    for _, r in ipairs(self.rows) do
        table.insert(parts, string.format("%s: %s | %s | peak=%s", r.label, r.rateStr, r.totalStr, r.peakStr))
    end
    self.lastDumpText = table.concat(parts, "\n")
end

function SN2PerfWindow:render()
    ISCollapsableWindow.render(self)
    self.frameCount = self.frameCount + 1
    local now = getTimestampMs()
    if now - (self.lastSampleMs or 0) >= 500 then
        self:sampleNow(false)
    end

    local pad = 14
    local maxW = math.max(100, self.width - pad * 2)
    local sc = self.summaryColor or { r = 0.45, g = 0.95, b = 0.55 }
    self:drawText(fitTextToWidth(self.summaryLine or "", maxW), pad, self.summaryY, sc.r, sc.g, sc.b, 1.0, UIFont.Small)
    self:drawText(fitTextToWidth(self.statusTip or "", maxW), pad, self.tipY, 0.72, 0.80, 0.88, 1.0, UIFont.Small)
end

function SN2PerfWindow:onResetPeaks()
    SN2Perf.reset()
    self.statusTip = pText("UI_SN2_PerfTipReset")
    self:sampleNow(true)
end

function SN2PerfWindow:onDumpLog()
    print("========== [SN2 Perf Snapshot] ==========")
    print(self.lastDumpText or self.summaryLine or "")
    print("=========================================")
    self.statusTip = pText("UI_SN2_PerfTipDumped")
end

function SN2PerfWindow:close()
    if SN2UIState and SN2UIState.saveWindowRect then
        SN2UIState.saveWindowRect("perf", self)
    end
    SN2Perf.enabled = false
    SN2Perf.buckets = {}
    if StorageNetwork2 and StorageNetwork2.setPerfMonitorEnabled then
        StorageNetwork2.setPerfMonitorEnabled(false)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SN2PerfWindow.instance = nil
end

function SN2PerfWindow.openOrFocus(playerNum)
    if SN2PerfWindow.instance and SN2PerfWindow.instance:getIsVisible() then
        SN2PerfWindow.instance:bringToTop()
        return
    end
    local core = getCore()
    local defW = 680
    local defH = 390
    local defX = math.floor((core:getScreenWidth() - defW) / 2) + 40
    local defY = math.floor((core:getScreenHeight() - defH) / 2) + 20
    local x, y, w, h = defX, defY, defW, defH
    if SN2UIState and SN2UIState.restoreWindowRect then
        x, y, w, h = SN2UIState.restoreWindowRect("perf", defX, defY, defW, defH, 560, 280)
    end
    local win = SN2PerfWindow:new(x, y, w, h, playerNum)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    SN2PerfWindow.instance = win
end
