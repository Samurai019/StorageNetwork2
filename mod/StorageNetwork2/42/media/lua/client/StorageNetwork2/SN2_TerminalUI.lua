require "ISUI/ISCollapsableWindow"
require "ISUI/ISTextEntryBox"
require "ISUI/ISButton"
require "ISUI/ISComboBox"
require "ISUI/ISPanel"
require "ISUI/ISModalDialog"
require "StorageNetwork2/SN2_UpgradeUI"
require "StorageNetwork2/SN2_MembersUI"
require "StorageNetwork2/SN2_PerfUI"
require "StorageNetwork2/SN2_NetClient"
require "StorageNetwork2/SN2_TransferAction"
require "StorageNetwork2/SN2_CraftUI"
require "StorageNetwork2/SN2_UIState"

SN2TerminalWindow = ISCollapsableWindow:derive("SN2TerminalWindow")
SN2TerminalWindow.instance = nil
SN2TerminalWindow.savedLayout = nil

local MAX_INTERACT_DIST = 4.5

local SORT_MODES = {
    { key = "COUNT",    textKey = "UI_SN2_Sort_COUNT" },
    { key = "NAME",     textKey = "UI_SN2_Sort_NAME" },
    { key = "CATEGORY", textKey = "UI_SN2_Sort_CATEGORY" },
    { key = "WEIGHT",   textKey = "UI_SN2_Sort_WEIGHT" },
}

local function sn2Text(key, a1, a2, a3, a4)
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

local function measureW(text, font)
    return getTextManager():MeasureStringX(font or UIFont.Small, tostring(text or ""))
end

local function getFontH(font)
    return getTextManager():getFontHeight(font or UIFont.Small)
end

-- Shared electricity check helper (grid power before shutoff OR active generator)
function SN2_SquareHasPower(square)
    if not square then return false end
    if square:haveElectricity() then return true end
    local shutDay = SandboxVars and SandboxVars.ElecShutModifier or -1
    if shutDay > -1 and GameTime:getInstance():getNightsSurvived() < shutDay then
        return true
    end
    return false
end

local function fitTextToWidth(text, maxPx, font)
    local s = tostring(text or "")
    if maxPx <= 12 or measureW(s, font) <= maxPx then
        return s
    end
    local ellipsis = "..."
    local ellW = measureW(ellipsis, font)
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
        if measureW(cand, font) <= target then
            best = mid
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    if best <= 0 then return ellipsis end
    return table.concat(chars, "", 1, best) .. ellipsis
end

local function translateCategory(rawCat)
    if not rawCat or rawCat == "" then return "" end
    local translated = getTextOrNull("IGUI_ItemCat_" .. tostring(rawCat))
    if translated and translated ~= "" then
        return translated
    end
    return tostring(rawCat)
end

-- Lightweight virtual-scrolled list panel with draggable column dividers
local SN2ItemListPanel = ISPanel:derive("SN2ItemListPanel")

function SN2ItemListPanel:new(x, y, w, h, rowH, parentWindow)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.parentWindow = parentWindow
    o.rowH = rowH
    o.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.96 }
    o.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.9 }
    o.lastClickTime = 0
    o.lastClickIndex = -1

    local saved = SN2TerminalWindow.savedLayout
    o.colCatW = (saved and saved.colCatW) or 165
    o.colWeightW = (saved and saved.colWeightW) or 84
    o.colCountW = (saved and saved.colCountW) or 92
    o.colGap = 12

    o.draggingDivider = nil
    o.dragStartX = 0
    o.dragStartCatW = 0
    o.dragStartWeightW = 0
    o.dragStartCountW = 0
    return o
end

function SN2ItemListPanel:getColumnMetrics()
    local gap = self.colGap
    local minNameW = 140
    local minCatW = 64
    local minWeightW = 54
    local minCountW = 58
    local padL = 10
    local padR = 8

    local countW = math.max(minCountW, self.colCountW)
    local weightW = math.max(minWeightW, self.colWeightW)
    local catW = math.max(minCatW, self.colCatW)

    local avail = self.width - padL - padR - gap * 3 - minNameW
    local sumRight = catW + weightW + countW
    if avail > 0 and sumRight > avail then
        local scale = avail / sumRight
        catW = math.max(minCatW, math.floor(catW * scale))
        weightW = math.max(minWeightW, math.floor(weightW * scale))
        countW = math.max(minCountW, math.floor(countW * scale))
    end

    local countX = self.width - padR - countW
    local weightX = countX - gap - weightW
    local catX = weightX - gap - catW
    local nameX = padL
    local nameW = math.max(60, catX - gap - nameX)

    local div1X = math.floor(catX - gap / 2)
    local div2X = math.floor(weightX - gap / 2)
    local div3X = math.floor(countX - gap / 2)

    return {
        nameX = nameX, nameW = nameW,
        catX = catX, catW = catW,
        weightX = weightX, weightW = weightW,
        countX = countX, countW = countW,
        div1X = div1X, div2X = div2X, div3X = div3X,
    }
end

function SN2ItemListPanel:hitTestDivider(x, y)
    if y < 0 or y > self.rowH + 2 then
        return nil
    end
    local m = self:getColumnMetrics()
    local tol = 6
    if math.abs(x - m.div1X) <= tol then return 1 end
    if math.abs(x - m.div2X) <= tol then return 2 end
    if math.abs(x - m.div3X) <= tol then return 3 end
    return nil
end

function SN2ItemListPanel:invalidateFittedText()
    local items = self.parentWindow and self.parentWindow.currentItems
    if not items then return end
    for i = 1, #items do
        items[i]._displayNameFit = nil
        items[i]._displayCatFit = nil
    end
end

function SN2ItemListPanel:prerender()
    ISPanel.prerender(self)
    local win = self.parentWindow
    local items = win.currentItems or {}
    local rowH = self.rowH
    local fontH = getFontH(UIFont.Small)
    local textOffsetY = math.floor((rowH - fontH) / 2)
    local m = self:getColumnMetrics()
    local y = 2

    local isFridge = (win.activeZone == "FRIDGE")
    if isFridge then
        self:drawRect(1, 1, self.width - 2, rowH - 2, 0.96, 0.10, 0.22, 0.32)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColName"), m.nameW, UIFont.Small), m.nameX, y + textOffsetY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColCategory"), m.catW, UIFont.Small), m.catX, y + textOffsetY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColWeight"), m.weightW, UIFont.Small), m.weightX, y + textOffsetY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColCount"), m.countW, UIFont.Small), m.countX, y + textOffsetY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    else
        self:drawRect(1, 1, self.width - 2, rowH - 2, 0.96, 0.14, 0.14, 0.16)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColName"), m.nameW, UIFont.Small), m.nameX, y + textOffsetY, 0.86, 0.86, 0.88, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColCategory"), m.catW, UIFont.Small), m.catX, y + textOffsetY, 0.86, 0.86, 0.88, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColWeight"), m.weightW, UIFont.Small), m.weightX, y + textOffsetY, 0.86, 0.86, 0.88, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(sn2Text("UI_SN2_ColCount"), m.countW, UIFont.Small), m.countX, y + textOffsetY, 0.86, 0.86, 0.88, 1.0, UIFont.Small)
    end

    local mouseX = self:getMouseX()
    local mouseY = self:getMouseY()
    local hoveredDiv = self.draggingDivider or self:hitTestDivider(mouseX, mouseY)
    local divs = { m.div1X, m.div2X, m.div3X }
    for idx = 1, 3 do
        local dx = divs[idx]
        if hoveredDiv == idx then
            if isFridge then
                self:drawRect(dx - 1, 2, 3, rowH - 4, 0.95, 0.45, 0.85, 1.0)
                self:drawRect(dx, rowH, 1, self.height - rowH - 2, 0.45, 0.45, 0.85, 1.0)
            else
                self:drawRect(dx - 1, 2, 3, rowH - 4, 0.95, 0.78, 0.78, 0.82)
                self:drawRect(dx, rowH, 1, self.height - rowH - 2, 0.45, 0.72, 0.72, 0.76)
            end
        else
            if isFridge then
                self:drawRect(dx, 4, 1, rowH - 8, 0.65, 0.35, 0.58, 0.76)
            else
                self:drawRect(dx, 4, 1, rowH - 8, 0.60, 0.42, 0.42, 0.46)
            end
        end
    end

    y = y + rowH

    if #items == 0 then
        local hintText
        if win.networkConflict then
            hintText = sn2Text("UI_SN2_NetworkConflictBanner")
        elseif isFridge and (win.fridgeMaxWeight or 0) <= 0 then
            local fridgeCap = math.floor((SN2_GetSandboxNumber and SN2_GetSandboxNumber("FridgeCapacity", 40, 10, 10000))
                    or (SandboxVars and SandboxVars.StorageNetwork2 and SandboxVars.StorageNetwork2.FridgeCapacity) or 40)
            hintText = sn2Text("UI_SN2_FridgeLockedHint", fridgeCap)
        elseif (not isFridge) and (win.normalMaxWeight or 0) <= 0 then
            local crateCap = math.floor((SN2_GetSandboxNumber and SN2_GetSandboxNumber("CrateCapacity", 80, 10, 10000))
                    or (SandboxVars and SandboxVars.StorageNetwork2 and SandboxVars.StorageNetwork2.CrateCapacity) or 80)
            hintText = sn2Text("UI_SN2_NormalNoCrateHint", crateCap)
        else
            hintText = sn2Text("UI_SN2_EmptyHint")
        end
        self:drawText(fitTextToWidth(hintText, self.width - 28, UIFont.Small), 14, y + 14, 0.72, 0.75, 0.80, 1.0, UIFont.Small)
        return
    end

    for i = 1, #items do
        if y + rowH > self.height - 2 then break end
        local row = items[i]
        local isSelected = (win.selectedKeys[row.key] == true)
        local isHovered = (not self.draggingDivider and mouseX >= 0 and mouseX <= self.width and mouseY >= y and mouseY < y + rowH)

        if isSelected then
            if isFridge then
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.85, 0.16, 0.42, 0.64)
            else
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.85, 0.28, 0.28, 0.32)
            end
        elseif isHovered then
            if isFridge then
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.65, 0.12, 0.24, 0.35)
            else
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.65, 0.18, 0.18, 0.21)
            end
        elseif i % 2 == 0 then
            if isFridge then
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.35, 0.10, 0.16, 0.22)
            else
                self:drawRect(2, y, self.width - 4, rowH - 1, 0.35, 0.11, 0.11, 0.13)
            end
        end

        local nameR, nameG, nameB = 0.92, 0.95, 0.98
        if row.isPureStack then
            nameR, nameG, nameB = 0.78, 0.96, 1.0
        end

        if row._displayNameFit == nil then
            row._displayNameFit = fitTextToWidth(row._displayFull, m.nameW, UIFont.Small)
        end
        if row._displayCatFit == nil then
            row._displayCatFit = fitTextToWidth(row._displayCat, m.catW, UIFont.Small)
        end

        self:drawText(row._displayNameFit, m.nameX, y + textOffsetY, nameR, nameG, nameB, 1.0, UIFont.Small)
        self:drawText(row._displayCatFit, m.catX, y + textOffsetY, 0.68, 0.78, 0.86, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(row._weightStr, m.weightW, UIFont.Small), m.weightX, y + textOffsetY, 0.68, 0.78, 0.86, 1.0, UIFont.Small)
        self:drawText(fitTextToWidth(row._countStr, m.countW, UIFont.Small), m.countX, y + textOffsetY, 0.45, 0.95, 0.65, 1.0, UIFont.Small)

        y = y + rowH
    end

    -- Visual drop highlight when dragging items from inventory over the list
    if ISMouseDrag.dragging ~= nil and self:isMouseOver() then
        local hr, hg, hb = 0.45, 0.95, 0.65
        if isFridge then
            hr, hg, hb = 0.45, 0.88, 1.0
        end
        self:drawRectBorder(1, 1, self.width - 2, self.height - 2, 0.95, hr, hg, hb)
        self:drawRectBorder(2, 2, self.width - 4, self.height - 4, 0.75, hr, hg, hb)
    end
end

function SN2ItemListPanel:onMouseDown(x, y)
    local div = self:hitTestDivider(x, y)
    if div then
        local m = self:getColumnMetrics()
        self.draggingDivider = div
        self.dragStartX = x
        self.dragStartCatW = m.catW
        self.dragStartWeightW = m.weightW
        self.dragStartCountW = m.countW
        return true
    end

    local rowIndex = math.floor((y - self.rowH - 2) / self.rowH) + 1
    local win = self.parentWindow
    local items = win.currentItems or {}
    if rowIndex >= 1 and rowIndex <= #items then
        local row = items[rowIndex]
        local ctrl = isCtrlKeyDown()
        local shift = isShiftKeyDown()

        if shift and win.lastSelectedIndex and win.lastSelectedIndex >= 1 and win.lastSelectedIndex <= #items then
            if not ctrl then
                win.selectedKeys = {}
            end
            local fromIdx = math.min(win.lastSelectedIndex, rowIndex)
            local toIdx = math.max(win.lastSelectedIndex, rowIndex)
            for i = fromIdx, toIdx do
                win.selectedKeys[items[i].key] = true
            end
            self.lastClickTime = 0
            self.lastClickIndex = -1
        elseif ctrl then
            if win.selectedKeys[row.key] then
                win.selectedKeys[row.key] = nil
            else
                win.selectedKeys[row.key] = true
            end
            win.lastSelectedIndex = rowIndex
            self.lastClickTime = 0
            self.lastClickIndex = -1
        else
            win.selectedKeys = {}
            win.selectedKeys[row.key] = true
            win.lastSelectedIndex = rowIndex

            local now = getTimestampMs()
            if self.lastClickIndex == rowIndex and (now - self.lastClickTime) < 350 then
                win:withdrawSelected(1)
                self.lastClickTime = 0
                self.lastClickIndex = -1
            else
                self.lastClickTime = now
                self.lastClickIndex = rowIndex
            end
        end

        win:updateSelectionStatus()
    elseif y > self.rowH then
        win:clearSelection()
    end
end

function SN2ItemListPanel:updateColumnDrag(curX)
    if not self.draggingDivider then return end
    local dx = curX - self.dragStartX
    local minNameW = 140
    local minCatW = 64
    local minWeightW = 54
    local minCountW = 58
    local padTotal = 18 + self.colGap * 3

    if self.draggingDivider == 1 then
        local maxCatW = math.max(minCatW, self.width - padTotal - minNameW - self.dragStartWeightW - self.dragStartCountW)
        self.colCatW = math.max(minCatW, math.min(maxCatW, math.floor(self.dragStartCatW - dx)))
    elseif self.draggingDivider == 2 then
        local pairSum = self.dragStartCatW + self.dragStartWeightW
        local newCatW = math.max(minCatW, math.min(pairSum - minWeightW, math.floor(self.dragStartCatW + dx)))
        self.colCatW = newCatW
        self.colWeightW = pairSum - newCatW
    elseif self.draggingDivider == 3 then
        local pairSum = self.dragStartWeightW + self.dragStartCountW
        local newWeightW = math.max(minWeightW, math.min(pairSum - minCountW, math.floor(self.dragStartWeightW + dx)))
        self.colWeightW = newWeightW
        self.colCountW = pairSum - newWeightW
    end

    self:invalidateFittedText()
end

function SN2ItemListPanel:onMouseMove(dx, dy)
    if self.draggingDivider then
        self:updateColumnDrag(self:getMouseX())
    end
end

function SN2ItemListPanel:onMouseMoveOutside(dx, dy)
    if self.draggingDivider then
        self:updateColumnDrag(self:getMouseX())
    end
end

function SN2ItemListPanel:onMouseUp(x, y)
    if self.draggingDivider then
        self.draggingDivider = nil
        self.parentWindow:saveWindowLayout()
        return true
    end
    if ISMouseDrag.dragging ~= nil then
        self.parentWindow:handleDroppedDrag(self.parentWindow:getActiveZone())
        return true
    end
end

function SN2ItemListPanel:onMouseUpOutside(x, y)
    if self.draggingDivider then
        self.draggingDivider = nil
        self.parentWindow:saveWindowLayout()
    end
end

function SN2ItemListPanel:onMouseWheel(del)
    local win = self.parentWindow
    if del > 0 then
        win:changeOffset(3)
    elseif del < 0 then
        win:changeOffset(-3)
    end
    return true
end

local DIVIDER_W = 14
local MIN_STORAGE_W = 500
local MIN_CRAFT_W = 480

local SN2SplitHandle = ISPanel:derive("SN2SplitHandle")

function SN2SplitHandle:new(x, y, width, height, owner)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.owner = owner
    o.dragging = false
    o.hovering = false
    o.dragOffsetX = math.floor(width / 2)
    o:noBackground()
    return o
end

function SN2SplitHandle:onMouseDown(x, y)
    self.dragging = true
    if self.owner then
        self.dragOffsetX = self.owner:getMouseX() - self:getX()
    end
    self:setCapture(true)
    return true
end

function SN2SplitHandle:onMouseMove(dx, dy)
    self.hovering = self:isMouseOver()
    if self.dragging and self.owner then
        self.owner:setSplitPosition(self.owner:getMouseX() - self.dragOffsetX)
    end
end

function SN2SplitHandle:onMouseMoveOutside(dx, dy)
    self.hovering = false
    if self.dragging and self.owner then
        self.owner:setSplitPosition(self.owner:getMouseX() - self.dragOffsetX)
    end
end

function SN2SplitHandle:onMouseUp(x, y)
    if self.dragging then
        self.dragging = false
        self:setCapture(false)
        if self.owner then
            self.owner:saveWindowLayout()
        end
    end
    return true
end

function SN2SplitHandle:onMouseUpOutside(x, y)
    return self:onMouseUp(x, y)
end

function SN2SplitHandle:render()
    local w = self:getWidth()
    local h = self:getHeight()
    local active = self.dragging or self:isMouseOver()
    local midX = math.floor(w / 2)

    self:drawRect(0, 0, w, h, 0.30, 0.06, 0.06, 0.07)
    self:drawRect(midX, 0, 1, h, active and 0.95 or 0.75, active and 0.72 or 0.36, active and 0.72 or 0.36, active and 0.76 or 0.40)

    -- Center grip pill with < | > indicator
    local gripH = 48
    local gripY = math.floor((h - gripH) / 2)
    if active then
        self:drawRect(1, gripY, w - 2, gripH, 0.92, 0.24, 0.24, 0.28)
        self:drawRectBorder(1, gripY, w - 2, gripH, 0.95, 0.76, 0.76, 0.80)
    else
        self:drawRect(1, gripY, w - 2, gripH, 0.88, 0.14, 0.14, 0.16)
        self:drawRectBorder(1, gripY, w - 2, gripH, 0.80, 0.40, 0.40, 0.44)
    end

    local cy = math.floor(h / 2)
    local ar, ag, ab = active and 0.95 or 0.72, active and 0.95 or 0.72, active and 0.98 or 0.76
    -- Left chevron (<)
    self:drawRect(3, cy, 2, 2, 1.0, ar, ag, ab)
    self:drawRect(4, cy - 2, 2, 2, 1.0, ar, ag, ab)
    self:drawRect(4, cy + 2, 2, 2, 1.0, ar, ag, ab)
    -- Center bar (|)
    self:drawRect(midX, gripY + 8, 1, gripH - 16, 0.9, ar, ag, ab)
    -- Right chevron (>)
    self:drawRect(w - 5, cy, 2, 2, 1.0, ar, ag, ab)
    self:drawRect(w - 6, cy - 2, 2, 2, 1.0, ar, ag, ab)
    self:drawRect(w - 6, cy + 2, 2, 2, 1.0, ar, ag, ab)
end

-- Main Terminal Window
function SN2TerminalWindow:new(x, y, width, height, playerNum, terminalObj, craftExpanded, storagePaneW, craftPaneW, wirelessItem)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.wirelessItem = wirelessItem
    o.remoteUnloaded = false
    o.usingBackupBattery = false
    o.backupBatteryCharge = 0
    o.backupBatteryName = ""
    o.title = wirelessItem and sn2Text("UI_SN2_WirelessTitleDefault") or sn2Text("UI_SN2_Title")
    o.playerNum = playerNum or 0
    o.terminalObj = terminalObj
    o.activeZone = "NORMAL" -- "NORMAL" or "FRIDGE"
    o.craftExpanded = (craftExpanded ~= false)
    o.storagePaneW = math.max(MIN_STORAGE_W, storagePaneW or width)
    o.craftPaneW = math.max(MIN_CRAFT_W, craftPaneW or 640)
    o.resizable = true
    o.minimumWidth = o.craftExpanded and (MIN_STORAGE_W + DIVIDER_W + MIN_CRAFT_W) or MIN_STORAGE_W
    o.minimumHeight = 560
    o.searchText = ""
    o.lastSearchText = ""
    o.categoryFilter = "ALL"
    o.sortIndex = 1
    o.ascending = false
    o.offset = 0
    o.pageSize = 14
    o.totalMatched = 0
    o.totalTypes = 0
    o.totalItems = 0
    o.currentWeight = 0
    o.maxWeight = 0
    o.normalCurrentWeight = 0
    o.normalMaxWeight = 0
    o.fridgeCurrentWeight = 0
    o.fridgeMaxWeight = 0
    o.hasIncinerator = false
    o.networkOverloaded = false
    o.networkConflict = false
    o.lastQueryMs = 0
    o.currentItems = {}
    o.selectedKeys = {}
    o.lastSelectedIndex = nil
    o.cachedStatsLine = ""
    o.cachedPageLine = ""
    o.statusMessage = sn2Text("UI_SN2_Ready")
    o.lastGuardCheckMs = 0
    return o
end

function SN2TerminalWindow:getActiveZone()
    return self.activeZone or "NORMAL"
end

function SN2TerminalWindow:handleDroppedDrag(targetZone)
    if not StorageNetwork2 or ISMouseDrag.dragging == nil or not self.terminalObj then return end
    local player = getSpecificPlayer(self.playerNum)
    if not player then return end

    local dragged = ISInventoryPane.getActualItems(ISMouseDrag.dragging)
    local zone = targetZone or self:getActiveZone()

    if ISMouseDrag.draggingFocus then
        if ISMouseDrag.draggingFocus.draggedItems then
            ISMouseDrag.draggingFocus.draggedItems:reset()
        end
        ISMouseDrag.draggingFocus:onMouseUp(0, 0)
    end
    ISMouseDrag.draggingFocus = nil
    ISMouseDrag.dragging = nil

    if dragged and #dragged > 0 then
        SN2_QueueDeposit(player, self.terminalObj, dragged, zone, self.wirelessItem)
    end
end

function SN2TerminalWindow:getSelectedCount()
    local count = 0
    for _ in pairs(self.selectedKeys) do
        count = count + 1
    end
    return count
end

function SN2TerminalWindow:clearSelection()
    self.selectedKeys = {}
    self.lastSelectedIndex = nil
    self:updateSelectionStatus()
end

function SN2TerminalWindow:updateSelectionStatus()
    local n = self:getSelectedCount()
    if n > 1 then
        self.statusMessage = sn2Text("UI_SN2_SelectedCount", n)
    end
end

function SN2TerminalWindow:saveWindowLayout()
    local expanded = (self.craftExpanded == true)
    local curW = self:getWidth()
    local sW = math.max(MIN_STORAGE_W, self.storagePaneW or curW)
    local cW = self.craftPaneW or 640
    if expanded then
        cW = math.max(MIN_CRAFT_W, curW - sW - DIVIDER_W)
        self.craftPaneW = cW
    else
        sW = math.max(MIN_STORAGE_W, curW)
        self.storagePaneW = sW
    end
    SN2TerminalWindow.savedLayout = {
        v = 4,
        x = math.floor(self:getX() + 0.5),
        y = math.floor(self:getY() + 0.5),
        h = math.floor(self:getHeight() + 0.5),
        craftExpanded = expanded,
        storagePaneW = math.floor(sW + 0.5),
        craftPaneW = math.floor(cW + 0.5),
        colCatW = self.listPanel and math.floor((self.listPanel.colCatW or 165) + 0.5) or 165,
        colWeightW = self.listPanel and math.floor((self.listPanel.colWeightW or 84) + 0.5) or 84,
        colCountW = self.listPanel and math.floor((self.listPanel.colCountW or 92) + 0.5) or 92,
        activeZone = self.activeZone or "NORMAL",
        sortIndex = self.sortIndex or 1,
        ascending = (self.ascending == true),
    }
    if SN2UIState and SN2UIState.setSection then
        SN2UIState.setSection("terminal", SN2TerminalWindow.savedLayout)
    end
end

function SN2TerminalWindow:updateTabVisuals()
    if not self.tabNormalBtn or not self.tabFridgeBtn then return end
    if self.activeZone == "FRIDGE" then
        self.tabNormalBtn.backgroundColor = { r = 0.10, g = 0.10, b = 0.12, a = 0.9 }
        self.tabNormalBtn.borderColor = { r = 0.32, g = 0.32, b = 0.36, a = 0.8 }
        self.tabFridgeBtn.backgroundColor = { r = 0.12, g = 0.34, b = 0.48, a = 0.96 }
        self.tabFridgeBtn.borderColor = { r = 0.45, g = 0.85, b = 1.0, a = 1.0 }
        if self.listPanel then
            self.listPanel.backgroundColor = { r = 0.06, g = 0.11, b = 0.16, a = 0.96 }
            self.listPanel.borderColor = { r = 0.30, g = 0.60, b = 0.82, a = 0.95 }
        end
    else
        self.tabNormalBtn.backgroundColor = { r = 0.22, g = 0.22, b = 0.25, a = 0.96 }
        self.tabNormalBtn.borderColor = { r = 0.72, g = 0.72, b = 0.76, a = 1.0 }
        self.tabFridgeBtn.backgroundColor = { r = 0.09, g = 0.12, b = 0.16, a = 0.9 }
        self.tabFridgeBtn.borderColor = { r = 0.26, g = 0.40, b = 0.52, a = 0.8 }
        if self.listPanel then
            self.listPanel.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.96 }
            self.listPanel.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.9 }
        end
    end
end

function SN2TerminalWindow:switchZone(zoneName)
    if self.activeZone == zoneName then return end
    self.activeZone = zoneName
    self.categoryFilter = "ALL"
    self.offset = 0
    self.selectedKeys = {}
    self.lastSelectedIndex = nil
    self:updateTabVisuals()
    self:refreshData()
    self:saveWindowLayout()
end

function SN2TerminalWindow:createChildren()
    ISCollapsableWindow.createChildren(self)

    local fontH = getFontH(UIFont.Small)
    local ctrlH = math.max(26, fontH + 10)
    local rowH = math.max(24, fontH + 8)
    self.ctrlH = ctrlH
    self.rowH = rowH

    -- Zone tabs: Normal Storage / Fridge Zone (also accept drag-and-drop directly)
    self.tabNormalBtn = ISButton:new(12, 26, 150, ctrlH, sn2Text("UI_SN2_TabNormal"), self, function(t)
        t:switchZone("NORMAL")
    end)
    self.tabNormalBtn:initialise()
    local origNormalUp = self.tabNormalBtn.onMouseUp
    self.tabNormalBtn.onMouseUp = function(btn, x, y)
        if ISMouseDrag.dragging ~= nil then
            self:handleDroppedDrag("NORMAL")
            return true
        end
        return origNormalUp(btn, x, y)
    end
    self:addChild(self.tabNormalBtn)

    self.tabFridgeBtn = ISButton:new(170, 26, 150, ctrlH, sn2Text("UI_SN2_TabFridge"), self, function(t)
        t:switchZone("FRIDGE")
    end)
    self.tabFridgeBtn:initialise()
    local origFridgeUp = self.tabFridgeBtn.onMouseUp
    self.tabFridgeBtn.onMouseUp = function(btn, x, y)
        if ISMouseDrag.dragging ~= nil then
            self:handleDroppedDrag("FRIDGE")
            return true
        end
        return origFridgeUp(btn, x, y)
    end
    self:addChild(self.tabFridgeBtn)
    self:updateTabVisuals()

    self.openCraftBtn = ISButton:new(330, 26, 130, ctrlH, sn2Text("UI_SN2_OpenCraftBtn"), self, function(t)
        t:toggleCraftPanel()
    end)
    self.openCraftBtn:initialise()
    self:addChild(self.openCraftBtn)
    self:updateOpenCraftButtonVisual()

    -- Search & filter bar
    self.searchBox = ISTextEntryBox:new("", 12, 60, 220, ctrlH)
    self.searchBox:initialise()
    self.searchBox:instantiate()
    self.searchBox:setPlaceholderText(sn2Text("UI_SN2_SearchPlaceholder"))
    self:addChild(self.searchBox)

    self.clearBtn = ISButton:new(240, 60, 58, ctrlH, sn2Text("UI_SN2_Clear"), self, SN2TerminalWindow.onClearSearch)
    self.clearBtn:initialise()
    self:addChild(self.clearBtn)

    self.categoryCombo = ISComboBox:new(306, 60, 180, ctrlH, self, SN2TerminalWindow.onCategoryChanged)
    self.categoryCombo:initialise()
    self.categoryCombo:addOptionWithData(sn2Text("UI_SN2_AllCategories", 0), "ALL")
    self:addChild(self.categoryCombo)

    local sortTitle = sn2Text("UI_SN2_SortPrefix", sn2Text(SORT_MODES[self.sortIndex].textKey))
    self.sortBtn = ISButton:new(494, 60, 106, ctrlH, sortTitle, self, SN2TerminalWindow.onCycleSort)
    self.sortBtn:initialise()
    self:addChild(self.sortBtn)

    local orderTitle = self.ascending and sn2Text("UI_SN2_OrderAsc") or sn2Text("UI_SN2_OrderDesc")
    self.orderBtn = ISButton:new(608, 60, 64, ctrlH, orderTitle, self, SN2TerminalWindow.onToggleOrder)
    self.orderBtn:initialise()
    self:addChild(self.orderBtn)

    self.listPanel = SN2ItemListPanel:new(12, 96, self.width - 24, 340, rowH, self)
    self.listPanel:initialise()
    self:addChild(self.listPanel)

    self.prevBtn = ISButton:new(12, 440, 66, ctrlH, sn2Text("UI_SN2_PrevPage"), self, SN2TerminalWindow.onPrevPage)
    self.prevBtn:initialise()
    self:addChild(self.prevBtn)

    self.nextBtn = ISButton:new(86, 440, 66, ctrlH, sn2Text("UI_SN2_NextPage"), self, SN2TerminalWindow.onNextPage)
    self.nextBtn:initialise()
    self:addChild(self.nextBtn)

    self.refreshBtn = ISButton:new(160, 440, 64, ctrlH, sn2Text("UI_SN2_Refresh"), self, SN2TerminalWindow.refreshData)
    self.refreshBtn:initialise()
    self:addChild(self.refreshBtn)

    self.upgradeBtn = ISButton:new(230, 440, 84, ctrlH, sn2Text("UI_SN2_NetworkStatusBtn"), self, SN2TerminalWindow.onOpenUpgrades)
    self.upgradeBtn:initialise()
    self:addChild(self.upgradeBtn)

    self.membersBtn = ISButton:new(150, 440, 78, ctrlH, sn2Text("UI_SN2_MembersBtn"), self, SN2TerminalWindow.onOpenMembers)
    self.membersBtn:initialise()
    self:addChild(self.membersBtn)

    local isDebug = (isDebugEnabled and isDebugEnabled()) or (getCore and getCore():getDebug())
    if isDebug then
        self.perfBtn = ISButton:new(150, 440, 74, ctrlH, sn2Text("UI_SN2_PerfBtn"), self, SN2TerminalWindow.onOpenPerf)
        self.perfBtn:initialise()
        self:addChild(self.perfBtn)
    end

    local withdrawSpecs = {
        { textKey = "UI_SN2_Withdraw1",   qty = 1 },
        { textKey = "UI_SN2_Withdraw5",   qty = 5 },
        { textKey = "UI_SN2_Withdraw10",  qty = 10 },
        { textKey = "UI_SN2_Withdraw50",  qty = 50 },
        { textKey = "UI_SN2_WithdrawAll", qty = -1 },
    }
    self.withdrawButtons = {}
    for _, spec in ipairs(withdrawSpecs) do
        local label = sn2Text(spec.textKey)
        local wBtn = ISButton:new(0, 440, 66, ctrlH, label, self, function(target)
            target:withdrawSelected(spec.qty)
        end)
        wBtn:initialise()
        self:addChild(wBtn)
        table.insert(self.withdrawButtons, { btn = wBtn, label = label })
    end

    self.deleteBtn = ISButton:new(0, 440, 80, ctrlH, sn2Text("UI_SN2_DeleteSelected"), self, SN2TerminalWindow.onRequestDeleteSelected)
    self.deleteBtn:initialise()
    self.deleteBtn.borderColor = { r = 0.85, g = 0.30, b = 0.30, a = 0.95 }
    self.deleteBtn.backgroundColor = { r = 0.35, g = 0.10, b = 0.10, a = 0.90 }
    self.deleteBtn.backgroundColorMouseOver = { r = 0.55, g = 0.16, b = 0.16, a = 0.95 }
    self.deleteBtn:setVisible(false)
    self:addChild(self.deleteBtn)

    if SN2CraftPanel then
        self.splitHandle = SN2SplitHandle:new(500, 32, DIVIDER_W, 500, self)
        self.splitHandle:initialise()
        self.splitHandle:instantiate()
        self.splitHandle:setVisible(self.craftExpanded == true)
        self:addChild(self.splitHandle)

        self.craftPanel = SN2CraftPanel:new(514, 32, 500, 500, self.playerNum, self.terminalObj, self.wirelessItem)
        self.craftPanel:initialise()
        self.craftPanel:instantiate()
        self.craftPanel:setVisible(self.craftExpanded == true)
        self:addChild(self.craftPanel)
        SN2CraftPanel.instance = self.craftPanel
    end

    self:layoutChildren(false)
    self:refreshData()
end

function SN2TerminalWindow:updateOpenCraftButtonVisual()
    if not self.openCraftBtn then return end
    local isOpen = (self.craftExpanded == true)
    local label = isOpen and sn2Text("UI_SN2_CloseCraftBtn") or sn2Text("UI_SN2_OpenCraftBtn")
    self.openCraftBtn:setTitle(label)
    if isOpen then
        self.openCraftBtn.backgroundColor = { r = 0.22, g = 0.22, b = 0.25, a = 0.96 }
        self.openCraftBtn.borderColor = { r = 0.72, g = 0.72, b = 0.76, a = 1.0 }
    else
        self.openCraftBtn.backgroundColor = { r = 0.15, g = 0.15, b = 0.17, a = 0.92 }
        self.openCraftBtn.borderColor = { r = 0.46, g = 0.46, b = 0.50, a = 0.95 }
    end
end

function SN2TerminalWindow:setSplitPosition(splitX)
    if not self.craftExpanded then return end
    local minLeft = MIN_STORAGE_W
    local maxLeft = math.max(minLeft, self.width - DIVIDER_W - MIN_CRAFT_W)
    local clamped = math.max(minLeft, math.min(maxLeft, math.floor(splitX)))
    if clamped ~= self.storagePaneW then
        self.storagePaneW = clamped
        self.craftPaneW = math.max(MIN_CRAFT_W, self.width - clamped - DIVIDER_W)
        self:layoutChildren(false)
    end
end

function SN2TerminalWindow:toggleCraftPanel()
    if SN2CraftInputPicker and SN2CraftInputPicker.closeInstance then
        SN2CraftInputPicker.closeInstance()
    end
    local screenW = getCore():getScreenWidth()
    if self.craftExpanded then
        -- Preserve exact left storage pane width; remember right craft pane width
        local curW = self:getWidth()
        local sW = math.max(MIN_STORAGE_W, math.min(curW - DIVIDER_W - MIN_CRAFT_W, self.storagePaneW or curW))
        self.storagePaneW = sW
        self.craftPaneW = math.max(MIN_CRAFT_W, curW - sW - DIVIDER_W)
        self.craftExpanded = false
        self.minimumWidth = MIN_STORAGE_W
        self:setWidth(sW)
    else
        -- Keep left storage pane at its current pixel width and expand crafting pane to the right (default 2:3 ratio)
        local sW = math.max(MIN_STORAGE_W, self:getWidth())
        local defaultCraftByRatio = math.max(MIN_CRAFT_W, math.floor((sW * 3) / 2 + 0.5))
        local targetCraftW = math.max(MIN_CRAFT_W, self.craftPaneW or defaultCraftByRatio)
        local maxTotalW = screenW - 20
        if sW + DIVIDER_W + targetCraftW > maxTotalW then
            targetCraftW = math.max(MIN_CRAFT_W, maxTotalW - sW - DIVIDER_W)
            if sW + DIVIDER_W + targetCraftW > maxTotalW then
                sW = math.max(MIN_STORAGE_W, maxTotalW - DIVIDER_W - targetCraftW)
            end
        end
        local totalW = sW + DIVIDER_W + targetCraftW
        self.storagePaneW = sW
        self.craftPaneW = targetCraftW
        self.craftExpanded = true
        self.minimumWidth = MIN_STORAGE_W + DIVIDER_W + MIN_CRAFT_W
        if self:getX() + totalW > screenW - 10 then
            self:setX(math.max(10, screenW - 10 - totalW))
        end
        self:setWidth(totalW)
    end
    self:updateOpenCraftButtonVisual()
    self:layoutChildren(true)
    if self.craftExpanded and self.craftPanel then
        self.craftPanel:refreshRecipes(true)
    end
    self:saveWindowLayout()
end

function SN2TerminalWindow:ensureButtonWidthCache()
    if self._btnWidthCache then
        return self._btnWidthCache
    end
    local sortSample = sn2Text("UI_SN2_SortPrefix", sn2Text("UI_SN2_Sort_CATEGORY"))
    local wOpen = measureW(sn2Text("UI_SN2_OpenCraftBtn"))
    local wClose = measureW(sn2Text("UI_SN2_CloseCraftBtn"))
    local c = {
        tabNormalW = math.max(120, measureW(sn2Text("UI_SN2_TabNormal")) + 32),
        tabFridgeW = math.max(120, measureW(sn2Text("UI_SN2_TabFridge")) + 32),
        craftW = math.max(115, math.max(wOpen, wClose) + 26),
        orderW = math.max(60, math.max(measureW(sn2Text("UI_SN2_OrderAsc")), measureW(sn2Text("UI_SN2_OrderDesc"))) + 18),
        sortW = math.max(96, measureW(sortSample) + 20),
        clearW = math.max(54, measureW(sn2Text("UI_SN2_Clear")) + 18),
        prevW = math.max(60, measureW(sn2Text("UI_SN2_PrevPage")) + 18),
        nextW = math.max(60, measureW(sn2Text("UI_SN2_NextPage")) + 18),
        upgW = math.max(84, measureW(sn2Text("UI_SN2_NetworkStatusBtn")) + 20),
        memW = math.max(72, measureW(sn2Text("UI_SN2_MembersBtn")) + 18),
        perfW = math.max(66, measureW(sn2Text("UI_SN2_PerfBtn")) + 18),
        refW = math.max(58, measureW(sn2Text("UI_SN2_Refresh")) + 18),
        delW = math.max(82, measureW(sn2Text("UI_SN2_DeleteSelected")) + 22),
    }
    if self.withdrawButtons then
        for i = 1, #self.withdrawButtons do
            local entry = self.withdrawButtons[i]
            entry.cachedW = math.max(56, measureW(entry.label) + 18)
        end
    end
    self._btnWidthCache = c
    return c
end

function SN2TerminalWindow:layoutChildren(refreshIfPageChanged)
    if not self.listPanel then return end

    local bw = self:ensureButtonWidthCache()
    local pad = 12
    local gap = 8
    local fontH = getFontH(UIFont.Small)
    local ctrlH = self.ctrlH or math.max(26, fontH + 10)
    local rowH = self.rowH or math.max(24, fontH + 8)
    local rh = self.resizable and self:resizeWidgetHeight() or 0
    local tabY = self:titleBarHeight() + 8

    local storageW
    if self.craftExpanded and self.craftPanel then
        local maxStorageW = math.max(MIN_STORAGE_W, self.width - DIVIDER_W - MIN_CRAFT_W)
        storageW = math.max(MIN_STORAGE_W, math.min(maxStorageW, self.storagePaneW or math.floor(self.width * 0.45)))
        self.storagePaneW = storageW
        self.craftPaneW = math.max(MIN_CRAFT_W, self.width - storageW - DIVIDER_W)
    else
        storageW = math.max(MIN_STORAGE_W, self.width)
        self.storagePaneW = storageW
    end

    -- Zone Tab Row
    local tabNormalW = bw.tabNormalW
    local tabFridgeW = bw.tabFridgeW
    self.tabNormalBtn:setX(pad)
    self.tabNormalBtn:setY(tabY)
    self.tabNormalBtn:setWidth(tabNormalW)
    self.tabNormalBtn:setHeight(ctrlH)

    self.tabFridgeBtn:setX(pad + tabNormalW + gap)
    self.tabFridgeBtn:setY(tabY)
    self.tabFridgeBtn:setWidth(tabFridgeW)
    self.tabFridgeBtn:setHeight(ctrlH)

    if self.openCraftBtn then
        local craftW = bw.craftW
        self.openCraftBtn:setX(storageW - pad - craftW)
        self.openCraftBtn:setY(tabY)
        self.openCraftBtn:setWidth(craftW)
        self.openCraftBtn:setHeight(ctrlH)
    end

    local topY = tabY + ctrlH + 8

    -- Search & Filter Row
    local orderW = bw.orderW
    local sortW = bw.sortW
    local catW = math.min(200, math.max(125, math.floor(storageW * 0.21)))
    local clearW = bw.clearW

    local orderX = storageW - pad - orderW
    local sortX = orderX - gap - sortW
    local catX = sortX - gap - catW
    local clearX = catX - gap - clearW
    local searchW = math.max(90, clearX - gap - pad)

    self.searchBox:setX(pad)
    self.searchBox:setY(topY)
    self.searchBox:setWidth(searchW)
    self.searchBox:setHeight(ctrlH)

    self.clearBtn:setX(clearX)
    self.clearBtn:setY(topY)
    self.clearBtn:setWidth(clearW)
    self.clearBtn:setHeight(ctrlH)

    self.categoryCombo:setX(catX)
    self.categoryCombo:setY(topY)
    self.categoryCombo:setWidth(catW)
    self.categoryCombo:setHeight(ctrlH)

    self.sortBtn:setX(sortX)
    self.sortBtn:setY(topY)
    self.sortBtn:setWidth(sortW)
    self.sortBtn:setHeight(ctrlH)

    self.orderBtn:setX(orderX)
    self.orderBtn:setY(topY)
    self.orderBtn:setWidth(orderW)
    self.orderBtn:setHeight(ctrlH)

    local footerBlockH = fontH * 2 + 12
    local footerY = self.height - rh - footerBlockH
    self.footerY = footerY

    local actionRow2Y = footerY - ctrlH - 10
    local actionRow1Y = actionRow2Y - ctrlH - 8

    -- Action Row 1: Prev, Next, Page label (left) + Refresh, Upgrade Info (right)
    local bx = pad
    local prevW = bw.prevW
    self.prevBtn:setX(bx)
    self.prevBtn:setY(actionRow1Y)
    self.prevBtn:setWidth(prevW)
    self.prevBtn:setHeight(ctrlH)
    bx = bx + prevW + gap

    local nextW = bw.nextW
    self.nextBtn:setX(bx)
    self.nextBtn:setY(actionRow1Y)
    self.nextBtn:setWidth(nextW)
    self.nextBtn:setHeight(ctrlH)
    bx = bx + nextW + 12

    self.pageLabelX = bx
    self.pageLabelY = actionRow1Y + math.floor((ctrlH - fontH) / 2)

    local upgW = bw.upgW
    local upgX = storageW - pad - upgW
    self.upgradeBtn:setX(upgX)
    self.upgradeBtn:setY(actionRow1Y)
    self.upgradeBtn:setWidth(upgW)
    self.upgradeBtn:setHeight(ctrlH)

    local memW = bw.memW
    local memX = upgX - gap - memW
    self.membersBtn:setX(memX)
    self.membersBtn:setY(actionRow1Y)
    self.membersBtn:setWidth(memW)
    self.membersBtn:setHeight(ctrlH)

    local perfW = bw.perfW
    local refW = bw.refW
    local refX
    if self.perfBtn and self.perfBtn:getIsVisible() then
        local perfX = memX - gap - perfW
        self.perfBtn:setX(perfX)
        self.perfBtn:setY(actionRow1Y)
        self.perfBtn:setWidth(perfW)
        self.perfBtn:setHeight(ctrlH)
        refX = perfX - gap - refW
    else
        refX = memX - gap - refW
    end
    self.refreshBtn:setX(refX)
    self.refreshBtn:setY(actionRow1Y)
    self.refreshBtn:setWidth(refW)
    self.refreshBtn:setHeight(ctrlH)

    self.pageLabelMaxW = math.max(0, refX - gap - self.pageLabelX)

    -- Action Row 2: Withdraw buttons (left) + Delete Selected button (right)
    local wx = pad
    for i = 1, #self.withdrawButtons do
        local entry = self.withdrawButtons[i]
        local wBtnW = entry.cachedW or math.max(56, measureW(entry.label) + 18)
        entry.btn:setX(wx)
        entry.btn:setY(actionRow2Y)
        entry.btn:setWidth(wBtnW)
        entry.btn:setHeight(ctrlH)
        wx = wx + wBtnW + gap
    end

    if self.deleteBtn then
        local delW = bw.delW
        self.deleteBtn:setX(storageW - pad - delW)
        self.deleteBtn:setY(actionRow2Y)
        self.deleteBtn:setWidth(delW)
        self.deleteBtn:setHeight(ctrlH)
    end

    local listY = topY + ctrlH + 10
    local listH = math.max(rowH * 4, actionRow1Y - listY - 10)
    local newListW = storageW - pad * 2
    local listWChanged = (self.listPanel:getWidth() ~= newListW)
    self.listPanel:setX(pad)
    self.listPanel:setY(listY)
    self.listPanel:setWidth(newListW)
    self.listPanel:setHeight(listH)
    if listWChanged then
        self.listPanel:invalidateFittedText()
    end

    -- Draggable center splitter + Embedded Crafting Panel on right side when expanded
    if self.splitHandle then
        if self.craftExpanded and self.craftPanel then
            local cy = self:titleBarHeight() + 2
            local ch = math.max(220, self.height - cy - rh - 2)
            self.splitHandle:setX(storageW)
            self.splitHandle:setY(cy)
            self.splitHandle:setWidth(DIVIDER_W)
            self.splitHandle:setHeight(ch)
            self.splitHandle:setVisible(true)
        else
            self.splitHandle:setVisible(false)
        end
    end

    if self.craftPanel then
        if self.craftExpanded then
            local cy = self:titleBarHeight() + 2
            local ch = math.max(220, self.height - cy - rh - 2)
            local cw = math.max(MIN_CRAFT_W, self.width - storageW - DIVIDER_W - 2)
            self.craftPanel:setX(storageW + DIVIDER_W)
            self.craftPanel:setY(cy)
            self.craftPanel:setWidth(cw)
            self.craftPanel:setHeight(ch)
            self.craftPanel:setVisible(true)
            self.craftPanel:layoutChildren()
        else
            self.craftPanel:setVisible(false)
        end
    end

    local newPageSize = math.max(3, math.floor((listH - rowH - 4) / rowH))
    if newPageSize ~= self.pageSize then
        self.pageSize = newPageSize
        if refreshIfPageChanged then
            self.pendingPageRefreshAtMs = getTimestampMs() + 120
        end
    end

    self._lastLayoutW = self.width
    self._lastLayoutH = self.height
    self._lastLayoutStorageW = storageW
    self._lastLayoutCraftExpanded = (self.craftExpanded == true)
end

function SN2TerminalWindow:onResize()
    local perfT0 = (SN2Perf and SN2Perf.enabled) and getTimestampMs() or nil
    ISCollapsableWindow.onResize(self)
    if self.craftExpanded then
        local maxLeft = math.max(MIN_STORAGE_W, self.width - DIVIDER_W - MIN_CRAFT_W)
        self.storagePaneW = math.max(MIN_STORAGE_W, math.min(maxLeft, self.storagePaneW or MIN_STORAGE_W))
        self.craftPaneW = math.max(MIN_CRAFT_W, self.width - self.storagePaneW - DIVIDER_W)
    else
        self.storagePaneW = math.max(MIN_STORAGE_W, self.width)
    end

    local expanded = (self.craftExpanded == true)
    if self.width == self._lastLayoutW
        and self.height == self._lastLayoutH
        and self.storagePaneW == self._lastLayoutStorageW
        and expanded == self._lastLayoutCraftExpanded
    then
        if perfT0 then
            SN2Perf.record("uiResize", getTimestampMs() - perfT0)
        end
        return
    end

    local now = getTimestampMs()
    if now - (self._lastResizeLayoutMs or 0) >= 33 then
        self._lastResizeLayoutMs = now
        self.pendingLayoutAtMs = nil
        self:layoutChildren(true)
    else
        self.pendingLayoutAtMs = now + 33
    end
    self.pendingLayoutSaveAtMs = now + 250
    if perfT0 then
        SN2Perf.record("uiResize", getTimestampMs() - perfT0)
    end
end

function SN2TerminalWindow:onOpenUpgrades()
    SN2UpgradeWindow.openOrFocus(self.playerNum, self.terminalObj)
end

function SN2TerminalWindow:onOpenMembers()
    if SN2MembersWindow and SN2MembersWindow.openOrFocus then
        SN2MembersWindow.openOrFocus(self.playerNum, self.terminalObj, self.wirelessItem)
    end
end

function SN2TerminalWindow:onOpenPerf()
    if SN2PerfWindow and SN2PerfWindow.openOrFocus then
        SN2PerfWindow.openOrFocus(self.playerNum)
    end
end

function SN2TerminalWindow:updateTitleBar()
    if self.wirelessItem or type(self.terminalObj) == "string" then
        local pct = 0
        if self.wirelessItem and StorageNetwork2 then
            pct = math.floor(StorageNetwork2.getWirelessBatteryLevel(self.wirelessItem) * 100 + 0.5)
        end
        local title = sn2Text("UI_SN2_WirelessWindowTitle", tostring(pct) .. "%")
        if self.remoteUnloaded then
            title = title .. " " .. sn2Text("UI_SN2_WirelessCachedTag")
        end
        if self.setTitle then
            self:setTitle(title)
        else
            self.title = title
        end
    else
        local title = sn2Text("UI_SN2_Title")
        if self.usingBackupBattery then
            local bPct = math.floor((self.backupBatteryCharge or 0) * 100 + 0.5)
            local bName = (self.backupBatteryName and self.backupBatteryName ~= "") and self.backupBatteryName or sn2Text("UI_SN2_TermBatteryFallbackName")
            title = sn2Text("UI_SN2_TermBackupTitle", tostring(bPct) .. "%", tostring(bName))
        end
        if self.setTitle then
            self:setTitle(title)
        else
            self.title = title
        end
    end
end

function SN2TerminalWindow:checkTerminalGuard()
    if not self.terminalObj then return end
    local player = getSpecificPlayer(self.playerNum)
    if not player or player:isDead() then
        self:close()
        return
    end

    if self.wirelessItem ~= nil or type(self.terminalObj) == "string" then
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            player:Say(sn2Text("UI_SN2_WirelessDisabled"))
            self:close()
            return
        end
        if self.wirelessItem ~= nil then
            if SN2_PlayerHasItem and not SN2_PlayerHasItem(player, self.wirelessItem) then
                player:Say(sn2Text("UI_SN2_WirelessLostItem"))
                self:close()
                return
            end
            if StorageNetwork2 and StorageNetwork2.getWirelessBatteryLevel(self.wirelessItem) <= 0.0001 then
                player:Say(sn2Text("UI_SN2_WirelessBatteryEmpty"))
                self:close()
                return
            end
        end
        if StorageNetwork2 then
            if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
                local nowMs = getTimestampMs and getTimestampMs() or 0
                if not self._lastMpInspectMs or (nowMs - self._lastMpInspectMs) >= 1500 then
                    self._lastMpInspectMs = nowMs
                    local args = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
                    SN2Net.request("inspect", args, function(st)
                        if SN2TerminalWindow.instance ~= self or not self:getIsVisible() then return end
                        if not st or not st.valid then
                            player:Say(sn2Text("UI_SN2_WirelessNotFound"))
                            self:close()
                            return
                        end
                        if st.conflict then
                            player:Say(sn2Text("UI_SN2_ClosedConflict"))
                            self:close()
                            return
                        end
                        if not st.powered then
                            player:Say(sn2Text("UI_SN2_ClosedNoPower"))
                            self:close()
                            return
                        end
                        if not st.hasWirelessStation then
                            player:Say(sn2Text("UI_SN2_WirelessNoStation"))
                            self:close()
                            return
                        end
                        self.remoteUnloaded = (st.remoteUnloaded == true)
                        self:updateTitleBar()
                    end)
                end
                self:updateTitleBar()
                return
            end
            local st = StorageNetwork2.inspectTerminalState(self.terminalObj)
            if not st or not st.valid then
                player:Say(sn2Text("UI_SN2_WirelessNotFound"))
                self:close()
                return
            end
            if st.conflict then
                player:Say(sn2Text("UI_SN2_ClosedConflict"))
                self:close()
                return
            end
            if not st.powered then
                player:Say(sn2Text("UI_SN2_ClosedNoPower"))
                self:close()
                return
            end
            if not st.hasWirelessStation then
                player:Say(sn2Text("UI_SN2_WirelessNoStation"))
                self:close()
                return
            end
            self.remoteUnloaded = (st.remoteUnloaded == true)
        end
        self:updateTitleBar()
        return
    end

    local sq = self.terminalObj:getSquare()
    if not sq then
        self:close()
        return
    end
    if StorageNetwork2 then
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            local nowMs = getTimestampMs and getTimestampMs() or 0
            if not self._lastMpInspectMs or (nowMs - self._lastMpInspectMs) >= 1500 then
                self._lastMpInspectMs = nowMs
                local args = SN2Net.buildTargetArgs(self.terminalObj, nil)
                SN2Net.request("inspect", args, function(st)
                    if SN2TerminalWindow.instance ~= self or not self:getIsVisible() then return end
                    if not st or not st.valid then
                        self:close()
                        return
                    end
                    if st.conflict then
                        player:Say(sn2Text("UI_SN2_ClosedConflict"))
                        self:close()
                        return
                    end
                    if not st.powered then
                        player:Say(sn2Text("UI_SN2_ClosedNoPower"))
                        self:close()
                        return
                    end
                    self.usingBackupBattery = (st.usingBackupBattery == true)
                    self.backupBatteryCharge = st.backupBatteryCharge or 0
                    self.backupBatteryName = st.backupBatteryName or ""
                    self:updateTitleBar()
                end)
            end
        else
            local st = StorageNetwork2.inspectTerminalState(self.terminalObj)
            if not st or not st.valid then
                self:close()
                return
            end
            if st.conflict then
                player:Say(sn2Text("UI_SN2_ClosedConflict"))
                self:close()
                return
            end
            if not st.powered then
                player:Say(sn2Text("UI_SN2_ClosedNoPower"))
                self:close()
                return
            end
            self.usingBackupBattery = (st.usingBackupBattery == true)
            self.backupBatteryCharge = st.backupBatteryCharge or 0
            self.backupBatteryName = st.backupBatteryName or ""
            self:updateTitleBar()
        end
    elseif not SN2_SquareHasPower(sq) then
        player:Say(sn2Text("UI_SN2_ClosedNoPower"))
        self:close()
        return
    end
    local closeDist = (SN2_GetInteractRange and (SN2_GetInteractRange() + 0.5)) or MAX_INTERACT_DIST
    local dx = player:getX() - (sq:getX() + 0.5)
    local dy = player:getY() - (sq:getY() + 0.5)
    local dz = math.abs(player:getZ() - sq:getZ())
    if dz > 0 or (dx * dx + dy * dy) > (closeDist * closeDist) then
        player:Say(sn2Text("UI_SN2_ClosedTooFar"))
        self:close()
    end
end

function SN2TerminalWindow:update()
    ISCollapsableWindow.update(self)
    if self.searchBox then
        local txt = self.searchBox:getInternalText() or ""
        if txt ~= self.lastSearchText then
            self.lastSearchText = txt
            self.searchText = txt
            self.offset = 0
            self:refreshData()
        end
    end

    local now = getTimestampMs()
    if self.pendingLayoutAtMs and now >= self.pendingLayoutAtMs then
        self.pendingLayoutAtMs = nil
        self._lastResizeLayoutMs = now
        self:layoutChildren(true)
    end
    if self.pendingPageRefreshAtMs and now >= self.pendingPageRefreshAtMs then
        self.pendingPageRefreshAtMs = nil
        self:refreshData()
    end
    if self.pendingLayoutSaveAtMs and now >= self.pendingLayoutSaveAtMs then
        self.pendingLayoutSaveAtMs = nil
        self:saveWindowLayout()
    end
    if now - self.lastGuardCheckMs >= 500 then
        self.lastGuardCheckMs = now
        self:checkTerminalGuard()
    end
end

function SN2TerminalWindow:render()
    ISCollapsableWindow.render(self)
    local fontH = getFontH(UIFont.Small)
    local storageW = self.storagePaneW or self.width
    if self.cachedPageLine and self.cachedPageLine ~= "" and (self.pageLabelMaxW or 0) > 40 then
        self:drawText(fitTextToWidth(self.cachedPageLine, self.pageLabelMaxW, UIFont.Small), self.pageLabelX, self.pageLabelY, 0.72, 0.80, 0.88, 1.0, UIFont.Small)
    end
    local maxFooterW = storageW - 24
    local sr, sg, sb = 0.65, 0.85, 1.0
    if self.networkConflict then
        sr, sg, sb = 1.0, 0.25, 0.25
    elseif self.networkOverloaded then
        sr, sg, sb = 1.0, 0.42, 0.30
    end
    self:drawText(fitTextToWidth(self.cachedStatsLine or "", maxFooterW, UIFont.Small), 12, self.footerY, sr, sg, sb, 1.0, UIFont.Small)
    self:drawText(fitTextToWidth(self.statusMessage or "", maxFooterW, UIFont.Small), 12, self.footerY + fontH + 4, 0.85, 0.90, 0.80, 1.0, UIFont.Small)
end

function SN2TerminalWindow:refreshData()
    local perfT0 = (SN2Perf and SN2Perf.enabled) and getTimestampMs() or nil
    if not StorageNetwork2 or not self.terminalObj then
        self.currentItems = {}
        self.cachedStatsLine = ""
        self.cachedPageLine = ""
        self.statusMessage = sn2Text("UI_SN2_NoBackend")
        if perfT0 then
            SN2Perf.record("uiRefresh", getTimestampMs() - perfT0)
        end
        return
    end

    local pageSize = self.pageSize or 14
    local sortMode = SORT_MODES[self.sortIndex].key

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local qGen = (self._queryGen or 0) + 1
        self._queryGen = qGen
        local args = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
        args.zone = self.activeZone
        args.search = self.searchText or ""
        args.category = self.categoryFilter or "ALL"
        args.sort = sortMode
        args.asc = self.ascending
        args.offset = self.offset
        args.limit = pageSize
        SN2Net.request("query", args, function(res)
            if SN2TerminalWindow.instance ~= self or not self:getIsVisible() or self._queryGen ~= qGen then
                return
            end
            if not res or not res.valid then
                if res and res.reason == "NOT_MEMBER" then
                    local p = getSpecificPlayer(self.playerNum)
                    if p then p:Say(sn2Text("UI_SN2_NotMember")) end
                    self:close()
                    return
                end
                if self.wirelessItem ~= nil or type(self.terminalObj) == "string" then
                    local p = getSpecificPlayer(self.playerNum)
                    if p then p:Say(sn2Text("UI_SN2_WirelessNotFound")) end
                    self:close()
                end
                return
            end
            if res.conflict or not res.powered or ((self.wirelessItem ~= nil or type(self.terminalObj) == "string") and not res.hasWirelessStation) then
                local p = getSpecificPlayer(self.playerNum)
                if p then
                    if res.conflict then
                        p:Say(sn2Text("UI_SN2_ClosedConflict"))
                    elseif not res.powered then
                        p:Say(sn2Text("UI_SN2_ClosedNoPower"))
                    else
                        p:Say(sn2Text("UI_SN2_WirelessNoStation"))
                    end
                end
                self:close()
                return
            end
            self:applyQueryResponse(res, pageSize, sortMode, perfT0)
        end)
        return
    end

    local res = StorageNetwork2.query(
        self.terminalObj,
        self.activeZone,
        self.searchText or "",
        self.categoryFilter or "ALL",
        sortMode,
        self.ascending,
        self.offset,
        pageSize
    )

    if not res then
        if perfT0 then
            SN2Perf.record("uiRefresh", getTimestampMs() - perfT0)
        end
        return
    end

    self:applyQueryResponse(res, pageSize, sortMode, perfT0)
end

function SN2TerminalWindow:applyQueryResponse(res, pageSize, sortMode, perfT0)
    self.totalMatched = math.floor(res.totalMatched or 0)
    self.totalTypes = math.floor(res.totalTypes or 0)
    self.totalItems = math.floor(res.totalItems or 0)
    self.currentWeight = res.currentWeight or 0
    self.maxWeight = res.maxWeight or 0
    self.normalCurrentWeight = res.normalCurrentWeight or 0
    self.normalMaxWeight = res.normalMaxWeight or 0
    self.fridgeCurrentWeight = res.fridgeCurrentWeight or 0
    self.fridgeMaxWeight = res.fridgeMaxWeight or 0
    self.hasIncinerator = (res.hasIncinerator == true)
    self.networkOverloaded = (res.overloaded == true)
    self.networkConflict = (res.conflict == true)
    self.remoteUnloaded = (res.remoteUnloaded == true)
    self.usingBackupBattery = (res.usingBackupBattery == true)
    self.backupBatteryCharge = res.backupBatteryCharge or 0
    self.backupBatteryName = res.backupBatteryName or ""
    self.lastQueryMs = res.elapsedMs or 0
    self:updateTitleBar()

    if self.deleteBtn then
        self.deleteBtn:setVisible(self.hasIncinerator and not self.networkConflict)
    end

    if self.offset > 0 and self.offset >= self.totalMatched then
        self.offset = math.max(0, math.floor((self.totalMatched - 1) / pageSize) * pageSize)
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            self:refreshData()
            return
        end
        res = StorageNetwork2.query(
            self.terminalObj,
            self.activeZone,
            self.searchText or "",
            self.categoryFilter or "ALL",
            sortMode,
            self.ascending,
            self.offset,
            pageSize
        )
        if not res then
            if perfT0 then
                SN2Perf.record("uiRefresh", getTimestampMs() - perfT0)
            end
            return
        end
    end

    self.currentItems = {}
    local isMP = SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()
    if res.items then
        local idx = 1
        while res.items[idx] ~= nil do
            local row = res.items[idx]
            local baseName = tostring(row.name or row.fullType)
            if isMP and row.fullType and row.fullType ~= "" then
                local locName = nil
                if getItemNameFromFullType then
                    locName = getItemNameFromFullType(row.fullType)
                end
                if (not locName or locName == "" or locName == row.fullType) and ScriptManager and ScriptManager.instance then
                    local si = ScriptManager.instance:FindItem(row.fullType)
                    if si and si.getDisplayName then
                        locName = si:getDisplayName()
                    end
                end
                if locName and locName ~= "" and locName ~= row.fullType then
                    baseName = locName
                end
            end
            local fullName = baseName
            if row.detail and row.detail ~= "" then
                fullName = fullName .. " " .. tostring(row.detail)
            end
            row._displayFull = fullName
            row._displayCat = translateCategory(row.category)
            row._weightStr = string.format("%.2f", tonumber(row.weight) or 0)
            row._countStr = "x" .. tostring(math.floor(tonumber(row.count) or 0))
            table.insert(self.currentItems, row)
            idx = idx + 1
        end
    end

    local totalPages = math.max(1, math.ceil(self.totalMatched / pageSize))
    local curPage = math.min(totalPages, math.floor(self.offset / pageSize) + 1)
    self.cachedPageLine = sn2Text("UI_SN2_PageInfo", curPage, totalPages)
    local weightStr = string.format("%.2f / %.1f", self.currentWeight, self.maxWeight)
    local capMult = tonumber(res.capacityMultiplier) or 1.0
    if math.abs(capMult - 1.0) >= 0.005 then
        local pct = math.floor((capMult - 1.0) * 100 + (capMult >= 1.0 and 0.5 or -0.5))
        local sign = (pct > 0) and "+" or ""
        weightStr = weightStr .. " (" .. sign .. tostring(pct) .. "%)"
    end
    self.cachedStatsLine = sn2Text(
        "UI_SN2_StatsLine",
        self.totalItems,
        self.totalTypes,
        weightStr,
        string.format("%.2f", self.lastQueryMs or 0)
    )
    if self.networkConflict then
        self.cachedStatsLine = sn2Text("UI_SN2_StatsConflictTag") .. " | " .. self.cachedStatsLine
    elseif self.networkOverloaded then
        self.cachedStatsLine = sn2Text("UI_SN2_StatsOverloadTag") .. " | " .. self.cachedStatsLine
    end

    if self.categoryCombo then
        local prevFilter = self.categoryFilter or "ALL"
        self.categoryCombo:clear()
        self.categoryCombo:addOptionWithData(sn2Text("UI_SN2_AllCategories", self.totalTypes), "ALL")
        local selectedIdx = 1
        if res.categories then
            local cIdx = 1
            while res.categories[cIdx] ~= nil do
                local c = res.categories[cIdx]
                local catLabel = translateCategory(c.name) .. " (" .. tostring(math.floor(c.count or 0)) .. ")"
                self.categoryCombo:addOptionWithData(catLabel, c.name)
                if c.name == prevFilter then
                    selectedIdx = cIdx + 1
                end
                cIdx = cIdx + 1
            end
        end
        self.categoryCombo.selected = selectedIdx
    end

    if SN2UpgradeWindow.instance and SN2UpgradeWindow.instance:getIsVisible() then
        SN2UpgradeWindow.instance:refreshStatus(self.terminalObj)
    end
    if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
        SN2CraftWindow.markInstanceDirty()
    end
    if perfT0 then
        SN2Perf.record("uiRefresh", getTimestampMs() - perfT0)
    end
end

function SN2TerminalWindow:changeOffset(delta)
    local pageSize = self.pageSize or 14
    local maxOffset = math.max(0, self.totalMatched - pageSize)
    local nextOffset = math.max(0, math.min(maxOffset, self.offset + delta))
    if nextOffset ~= self.offset then
        self.offset = nextOffset
        self:refreshData()
    end
end

function SN2TerminalWindow:onPrevPage()
    self:changeOffset(-(self.pageSize or 14))
end

function SN2TerminalWindow:onNextPage()
    self:changeOffset(self.pageSize or 14)
end

function SN2TerminalWindow:onClearSearch()
    self.searchBox:setText("")
    self.searchText = ""
    self.lastSearchText = ""
    self.offset = 0
    self:refreshData()
end

function SN2TerminalWindow:onCategoryChanged()
    local data = self.categoryCombo:getOptionData(self.categoryCombo.selected)
    self.categoryFilter = data or "ALL"
    self.offset = 0
    self:refreshData()
end

function SN2TerminalWindow:onCycleSort()
    self.sortIndex = (self.sortIndex % #SORT_MODES) + 1
    local title = sn2Text("UI_SN2_SortPrefix", sn2Text(SORT_MODES[self.sortIndex].textKey))
    self.sortBtn:setTitle(title)
    self.offset = 0
    self:refreshData()
    self:saveWindowLayout()
end

function SN2TerminalWindow:onToggleOrder()
    self.ascending = not self.ascending
    self.orderBtn:setTitle(self.ascending and sn2Text("UI_SN2_OrderAsc") or sn2Text("UI_SN2_OrderDesc"))
    self.offset = 0
    self:refreshData()
    self:saveWindowLayout()
end

function SN2TerminalWindow:withdrawSelected(qty)
    if not StorageNetwork2 or not self.terminalObj then return end

    local keys = {}
    for k, v in pairs(self.selectedKeys) do
        if v then
            table.insert(keys, k)
        end
    end
    if #keys == 0 then
        self.statusMessage = sn2Text("UI_SN2_SelectFirst")
        return
    end

    local player = getSpecificPlayer(self.playerNum)
    if not player then return end

    local requested = (qty < 0) and -1 or qty
    if requested == 0 then return end

    SN2_QueueWithdraw(player, self.terminalObj, self.activeZone, keys, requested, self.wirelessItem)
end

function SN2TerminalWindow:onRequestDeleteSelected()
    if not StorageNetwork2 or not self.terminalObj or not self.hasIncinerator or self.networkConflict then return end

    local keys = {}
    for k, v in pairs(self.selectedKeys) do
        if v then
            table.insert(keys, k)
        end
    end
    if #keys == 0 then
        self.statusMessage = sn2Text("UI_SN2_SelectFirst")
        return
    end

    local msg
    if #keys == 1 then
        local displayName = keys[1]
        for _, row in ipairs(self.currentItems or {}) do
            if row.key == keys[1] then
                displayName = row._displayFull or row.name or keys[1]
                break
            end
        end
        msg = sn2Text("UI_SN2_DeleteConfirmOne", displayName)
    else
        msg = sn2Text("UI_SN2_DeleteConfirmMany", #keys)
    end

    if self.deleteModal then
        self.deleteModal:setVisible(false)
        self.deleteModal:removeFromUIManager()
        self.deleteModal = nil
    end

    local targetZone = self.activeZone
    local core = getCore()
    local mw = 420
    local mh = 150
    local mx = math.floor((core:getScreenWidth() - mw) / 2)
    local my = math.floor((core:getScreenHeight() - mh) / 2)
    local modal = ISModalDialog:new(mx, my, mw, mh, msg, true, self, SN2TerminalWindow.onConfirmDeleteSelected, self.playerNum, keys, targetZone)
    modal:initialise()
    modal:addToUIManager()
    modal:bringToTop()
    self.deleteModal = modal
end

function SN2TerminalWindow:onConfirmDeleteSelected(button, keys, targetZone)
    self.deleteModal = nil
    if not button or button.internal ~= "YES" then return end
    if SN2TerminalWindow.instance ~= self or not self:getIsVisible() then return end
    if not StorageNetwork2 or not self.terminalObj or not keys then return end
    if not self.hasIncinerator or self.networkConflict then return end

    local zone = targetZone or self.activeZone
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local remaining = #keys
        local totalDeleted = 0
        local groupsDeleted = 0
        local baseArgs = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
        for _, key in ipairs(keys) do
            local reqArgs = {
                tx = baseArgs.tx, ty = baseArgs.ty, tz = baseArgs.tz, netId = baseArgs.netId,
                zone = zone, bucketKey = key, count = 99999999,
            }
            SN2Net.request("delete", reqArgs, function(res)
                remaining = remaining - 1
                if res then
                    local d = math.floor(res.deleted or 0)
                    if d > 0 then
                        totalDeleted = totalDeleted + d
                        groupsDeleted = groupsDeleted + 1
                    end
                    if SN2TerminalWindow.instance == self and zone == self.activeZone then
                        self.selectedKeys[key] = nil
                    end
                end
                if remaining <= 0 and SN2TerminalWindow.instance == self and self:getIsVisible() then
                    self.statusMessage = sn2Text("UI_SN2_DeleteDone", groupsDeleted, totalDeleted, "0.00")
                    self:refreshData()
                end
            end)
        end
        return
    end

    local totalDeleted = 0
    local groupsDeleted = 0
    local totalMs = 0
    for _, key in ipairs(keys) do
        local res = StorageNetwork2.deleteItems(self.terminalObj, zone, key, 99999999)
        if res then
            local d = math.floor(res.deleted or 0)
            totalMs = totalMs + (res.elapsedMs or 0)
            if d > 0 then
                totalDeleted = totalDeleted + d
                groupsDeleted = groupsDeleted + 1
            end
            if zone == self.activeZone then
                self.selectedKeys[key] = nil
            end
        end
    end

    self.statusMessage = sn2Text("UI_SN2_DeleteDone", groupsDeleted, totalDeleted, string.format("%.2f", totalMs))
    self:refreshData()
end

function SN2TerminalWindow:close()
    self:saveWindowLayout()
    if self.deleteModal then
        self.deleteModal:setVisible(false)
        self.deleteModal:removeFromUIManager()
        self.deleteModal = nil
    end
    if SN2UpgradeWindow.instance then
        SN2UpgradeWindow.instance:close()
    end
    if SN2CraftInputPicker and SN2CraftInputPicker.closeInstance then
        SN2CraftInputPicker.closeInstance()
    end
    if SN2CraftPanel then
        SN2CraftPanel.instance = nil
    end
    if StorageNetwork2 then
        StorageNetwork2.saveIfDirty()
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SN2TerminalWindow.instance = nil
end

function SN2TerminalWindow.openWithTarget(playerNum, terminalTarget, wirelessItem)
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
        local inst = SN2TerminalWindow.instance
        if inst.terminalObj ~= terminalTarget or inst.wirelessItem ~= wirelessItem then
            inst.selectedKeys = {}
            inst.lastSelectedIndex = nil
            inst.offset = 0
            if inst.deleteModal then
                inst.deleteModal:setVisible(false)
                inst.deleteModal:removeFromUIManager()
                inst.deleteModal = nil
            end
        end
        inst.terminalObj = terminalTarget
        inst.wirelessItem = wirelessItem
        inst.remoteUnloaded = false
        if inst.craftPanel then
            inst.craftPanel.terminalObj = terminalTarget
            inst.craftPanel.wirelessItem = wirelessItem
        end
        inst:updateTitleBar()
        inst:refreshData()
        inst:bringToTop()
        if SN2CraftPanel and SN2CraftPanel.markInstanceDirty then
            SN2CraftPanel.markInstanceDirty()
        end
        return
    end
    local core = getCore()
    local screenW = core:getScreenWidth()
    local screenH = core:getScreenHeight()

    if SN2TerminalWindow.savedLayout == nil and SN2UIState and SN2UIState.getSection then
        SN2TerminalWindow.savedLayout = SN2UIState.getSection("terminal")
    end
    local saved = SN2TerminalWindow.savedLayout
    local useSaved = (saved and saved.v == 4)
    local craftExpanded = (not useSaved) or (saved.craftExpanded ~= false)

    -- Default expanded size scales proportionally with display resolution (2560x1440 on 4K)
    -- with a 2:3 left/right width split around the center divider.
    local minTotalW = MIN_STORAGE_W + DIVIDER_W + MIN_CRAFT_W
    local defaultTotalW = math.min(screenW - 20, math.max(minTotalW, math.floor(screenW * 2 / 3 + 0.5)))
    local defaultH = math.min(screenH - 40, math.max(660, math.floor(screenH * 2 / 3 + 0.5)))
    local defaultAvailW = math.max(MIN_STORAGE_W + MIN_CRAFT_W, defaultTotalW - DIVIDER_W)
    local defaultStorageW = math.max(MIN_STORAGE_W, math.floor(defaultAvailW * 2 / 5 + 0.5))
    local defaultCraftW = math.max(MIN_CRAFT_W, defaultAvailW - defaultStorageW)
    if defaultStorageW + defaultCraftW > defaultAvailW then
        defaultStorageW = math.max(MIN_STORAGE_W, defaultAvailW - defaultCraftW)
    end

    local storagePaneW = math.max(MIN_STORAGE_W, (useSaved and saved.storagePaneW) or defaultStorageW)
    local craftPaneW = math.max(MIN_CRAFT_W, (useSaved and saved.craftPaneW) or defaultCraftW)

    if craftExpanded and storagePaneW + DIVIDER_W + craftPaneW > screenW - 20 then
        craftPaneW = math.max(MIN_CRAFT_W, screenW - 20 - storagePaneW - DIVIDER_W)
        if storagePaneW + DIVIDER_W + craftPaneW > screenW - 20 then
            storagePaneW = math.max(MIN_STORAGE_W, screenW - 20 - DIVIDER_W - craftPaneW)
        end
    end

    local w = craftExpanded and (storagePaneW + DIVIDER_W + craftPaneW) or storagePaneW
    local h = (useSaved and saved.h) or defaultH
    local x = (useSaved and saved.x) or math.floor((screenW - w) / 2)
    local y = (useSaved and saved.y) or math.max(20, math.floor((screenH - h) / 2))

    w = math.min(w, screenW - 20)
    h = math.min(h, screenH - 20)
    x = math.max(0, math.min(x, screenW - w))
    y = math.max(0, math.min(y, screenH - h))

    local win = SN2TerminalWindow:new(x, y, w, h, playerNum or 0, terminalTarget, craftExpanded, storagePaneW, craftPaneW, wirelessItem)
    if useSaved then
        if saved.activeZone == "FRIDGE" or saved.activeZone == "NORMAL" then
            win.activeZone = saved.activeZone
        end
        if type(saved.sortIndex) == "number" then
            local si = math.floor(saved.sortIndex + 0.5)
            if si >= 1 and si <= #SORT_MODES then
                win.sortIndex = si
            end
        end
        if type(saved.ascending) == "boolean" then
            win.ascending = saved.ascending
        end
    end
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    win:updateTitleBar()
    SN2TerminalWindow.instance = win
    if win.craftExpanded and win.craftPanel then
        win.craftPanel:refreshRecipes(false)
    end
end

function SN2TerminalWindow.openForObject(playerNum, terminalObj)
    SN2TerminalWindow.openWithTarget(playerNum, terminalObj, nil)
end

function SN2TerminalWindow.openForWireless(playerNum, wirelessItem)
    if not wirelessItem then return end
    local md = wirelessItem:getModData()
    local netId = md and md.sn2NetworkId
    if not netId or netId == "" then return end
    SN2TerminalWindow.openWithTarget(playerNum, netId, wirelessItem)
end
