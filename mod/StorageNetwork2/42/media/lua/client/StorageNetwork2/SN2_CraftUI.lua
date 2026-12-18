require "ISUI/ISPanel"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "ISUI/ISComboBox"
require "ISUI/ISButton"
require "TimedActions/ISBaseTimedAction"
require "TimedActions/ISTimedActionQueue"
require "Entity/TimedActions/ISHandcraftAction"
require "StorageNetwork2/SN2_NetClient"
require "StorageNetwork2/SN2_UIState"

-- ============================================================
-- SN2_CraftUI.lua: Direct Terminal Crafting UI & Action Chain
-- Reads all InHandCraft/AnySurfaceCraft recipes + StorageVault
-- NORMAL/FRIDGE + player/nearby containers with zero count cap.
-- ============================================================

local FONT_SMALL = UIFont.Small
local FONT_MEDIUM = UIFont.Medium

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
    return getTextManager():MeasureStringX(font or FONT_SMALL, tostring(text or ""))
end

local function getFontH(font)
    return getTextManager():getFontHeight(font or FONT_SMALL)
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

local function syncListScrollbar(list)
    if not list then return end
    local ih = list.itemheight or 46
    local items = list.items
    local count = (items and #items) or 0
    for i = 1, count do
        if items[i] then
            items[i].height = ih
        end
    end
    list:setScrollHeight(count * ih)
    if list.vscroll then
        local sbW = (list.vscroll:getWidth() > 0) and list.vscroll:getWidth() or 13
        list.vscroll:setX(math.max(0, list:getWidth() - sbW))
        list.vscroll:setY(0)
        list.vscroll:setWidth(sbW)
        list.vscroll:setHeight(list:getHeight())
    end
    if list.updateScrollbars then
        list:updateScrollbars()
    end
end

local function translateCraftCategory(catRaw)
    local key = tostring(catRaw or "General")
    local b42 = getTextOrNull("IGUI_CraftingCategories_" .. key)
    if b42 and b42 ~= "" then
        return b42
    end
    local legacy = getTextOrNull("IGUI_CraftCategory_" .. key)
    if legacy and legacy ~= "" then
        return legacy
    end
    return key
end

-- ============================================================
-- Container Collection & Origin Helpers
-- ============================================================

SN2CraftUtils = SN2CraftUtils or {}

function SN2CraftUtils.collectRealContainersTable(player, playerNum)
    local out = {}
    local seen = {}
    local function addCont(cont)
        if cont and not seen[cont] then
            seen[cont] = true
            table.insert(out, cont)
        end
    end

    if not player then return out end
    if ISInventoryPaneContextMenu and ISInventoryPaneContextMenu.getContainers then
        local vanillaConts = ISInventoryPaneContextMenu.getContainers(player)
        if vanillaConts then
            for i = 0, vanillaConts:size() - 1 do
                addCont(vanillaConts:get(i))
            end
        end
    end

    local mainInv = player:getInventory()
    addCont(mainInv)

    -- Include worn/carried backpacks and sub-containers
    if mainInv then
        local items = mainInv:getItems()
        if items then
            for i = 0, items:size() - 1 do
                local it = items:get(i)
                if it and it:IsInventoryContainer() then
                    addCont(it:getItemContainer())
                end
            end
        end
    end

    -- Include player inventory UI sub-containers
    local pNum = playerNum or (player.getPlayerNum and player:getPlayerNum()) or 0
    if getPlayerInventory then
        local pPage = getPlayerInventory(pNum)
        if pPage and pPage.backpacks then
            for _, bp in ipairs(pPage.backpacks) do
                if bp and bp.inventory then
                    addCont(bp.inventory)
                end
            end
        end
    end

    -- Include nearby loot containers around the player
    if getPlayerLoot then
        local lPage = getPlayerLoot(pNum)
        if lPage and lPage.backpacks then
            for _, bp in ipairs(lPage.backpacks) do
                if bp and bp.inventory then
                    addCont(bp.inventory)
                end
            end
        end
    end

    return out
end

function SN2CraftUtils.toJavaContainerList(luaTable)
    local list = ArrayList.new()
    if luaTable then
        for _, c in ipairs(luaTable) do
            if c then
                list:add(c)
            end
        end
    end
    return list
end

function SN2CraftUtils.resolveRecipeIcon(recipeName, firstOutputFullType)
    if recipeName and recipeName ~= "" and ScriptManager and ScriptManager.instance then
        local recipe = ScriptManager.instance:getCraftRecipe(recipeName)
        if recipe then
            local tex = recipe:getIconTexture()
            if tex then return tex end
        end
    end
    if firstOutputFullType and firstOutputFullType ~= "" and getScriptItem then
        local sItem = getScriptItem(firstOutputFullType)
        if sItem and sItem.getNormalTexture then
            return sItem:getNormalTexture()
        end
    end
    return nil
end

function SN2CraftUtils.resolveItemIcon(fullType)
    if fullType and fullType ~= "" and getScriptItem then
        local sItem = getScriptItem(fullType)
        if sItem and sItem.getNormalTexture then
            return sItem:getNormalTexture()
        end
    end
    return nil
end

function SN2CraftUtils.calcPrepTicks(withdrawCount)
    if not withdrawCount or withdrawCount <= 0 then
        return 1
    end
    local scale = (SN2_GetTransferTimeScale and SN2_GetTransferTimeScale()) or 1.0
    if scale <= 0 then
        return 1
    end
    local baseTicks = math.max(15, math.min(90, withdrawCount * 2))
    return math.max(1, math.floor(baseTicks * scale + 0.5))
end

function SN2CraftUtils.calcWorkbenchEfficiency(workbenchCount, mode)
    local maxBenches = (SN2_GetMaxWorkbenches and SN2_GetMaxWorkbenches()) or 1
    local perBenchPct = (SN2_GetWorkbenchEffPercent and SN2_GetWorkbenchEffPercent()) or 50
    local perBench = perBenchPct / 100.0
    local effBenches = math.min(maxBenches, math.max(0, math.floor(workbenchCount or 0)))
    if effBenches <= 0 then
        return 1.0
    end
    if mode == "DELEGATED" then
        return math.max(0.1, effBenches * perBench)
    end
    return 1.0 + effBenches * perBench
end

function SN2CraftUtils.calcWorkbenchMaxTime(player, craftRecipe, terminalObj, mode)
    if not craftRecipe then return 1 end
    if player and player.isTimedActionInstant and player:isTimedActionInstant() then
        return 1
    end
    local wbCount = 1
    if StorageNetwork2 and terminalObj and type(terminalObj) ~= "string" then
        local st = StorageNetwork2.inspectTerminalState(terminalObj)
        if st and st.workbenchCount then
            wbCount = st.workbenchCount
        end
    elseif SN2CraftWindow and SN2CraftWindow.instance and SN2CraftWindow.instance.terminalObj == terminalObj then
        wbCount = math.max(1, SN2CraftWindow.instance.workbenchCount or 1)
    elseif StorageNetwork2 and terminalObj then
        local st = StorageNetwork2.inspectTerminalState(terminalObj)
        if st and st.workbenchCount then
            wbCount = st.workbenchCount
        end
    end
    local mult = SN2CraftUtils.calcWorkbenchEfficiency(wbCount, mode)
    local baseTicks = craftRecipe:getTime(player) * 5
    return math.max(1, math.floor((baseTicks / mult) + 0.5))
end

local function notifyWorkbenchAnim(terminalObj, active, frame)
    if not terminalObj or not StorageNetwork2 then return end
    local f = math.floor(frame or 0)
    StorageNetwork2.setWorkbenchWorkingAnimation(terminalObj, active == true, f)
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local targetArgs = SN2Net.buildTargetArgs(terminalObj)
        if targetArgs.tx ~= nil and targetArgs.ty ~= nil and targetArgs.tz ~= nil then
            SN2Net.notify("workbenchAnim", {
                tx = targetArgs.tx,
                ty = targetArgs.ty,
                tz = targetArgs.tz,
                active = active == true,
                frame = f,
            })
        end
    end
end

-- ============================================================
-- Timed Action 1: Prepare Ingredients from Vault (Blue Flicker)
-- ============================================================

SN2CraftStepPrepareAction = ISBaseTimedAction:derive("SN2CraftStepPrepareAction")

function SN2CraftStepPrepareAction:isValid()
    if not self.session or not self.session.active then return false end
    return SN2CraftWindow.isSessionInRangeAndPowered(self.session)
end

function SN2CraftStepPrepareAction:update()
    if self.session and self.session.terminalObj and type(self.session.terminalObj) ~= "string" then
        self.character:faceThisObject(self.session.terminalObj)
    end
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStagePrep",
                tostring(self.session.completedCount + 1), tostring(self.session.totalCount))
    end
end

function SN2CraftStepPrepareAction:create()
    ISBaseTimedAction.create(self)
    if not StorageNetwork2 then
        self.plan = nil
        self.maxTime = 1
        return
    end
    local realTbl = SN2CraftUtils.collectRealContainersTable(self.character, self.session.playerNum)
    local prefs = self.session.preferredTypes or SN2CraftPanel.getRecipePreferredInputs(self.character, self.session.recipeName)
    self.plan = StorageNetwork2.planCraftStep(
            self.session.terminalObj,
            self.character,
            realTbl,
            self.session.recipeName,
            prefs
    )
    if self.plan and self.plan.ok then
        local count = math.floor(self.plan.totalToWithdraw or 0)
        self.maxTime = SN2CraftUtils.calcPrepTicks(count)
    else
        self.maxTime = 1
    end
end

function SN2CraftStepPrepareAction:start()
    self.session.currentStage = "PREPARE"
    self.session.currentAction = self
    if self.plan and self.plan.ok and math.floor(self.plan.totalToWithdraw or 0) > 0 then
        self:setActionAnim("Loot")
        if SN2TransferFlicker and SN2TransferFlicker.start and self.session.terminalObj then
            SN2TransferFlicker.start(
                self.session.terminalObj,
                math.max(1.2, self.maxTime / 30.0),
                "BOTH",
                self.session.wirelessItem ~= nil
            )
        end
    end
end

function SN2CraftStepPrepareAction:stop()
    ISBaseTimedAction.stop(self)
    if self.session and self.session.active then
        SN2CraftWindow.onCraftInterrupted(self.session)
    end
end

function SN2CraftStepPrepareAction:perform()
    ISBaseTimedAction.perform(self)
    local s = self.session
    if not s or not s.active then return end

    if not self.plan or not self.plan.ok then
        local reason = self.plan and self.plan.reason or "MISSING_INPUTS"
        SN2CraftWindow.onCraftError(s, reason)
        return
    end

    -- Track original real containers for kept tools already held in bags/crates
    if self.plan.realToolOrigins then
        for _, rEntry in ipairs(self.plan.realToolOrigins) do
            if rEntry.item and rEntry.container and not s.seenRealTools[rEntry.item] then
                s.seenRealTools[rEntry.item] = true
                table.insert(s.realToolOrigins, {
                    item = rEntry.item,
                    container = rEntry.container,
                })
            end
        end
    end

    -- Withdraw needed items from StorageVault into player main inventory
    local inv = self.character:getInventory()
    local withdrawnWeight = 0.0
    if StorageNetwork2 and self.plan.withdraws and inv then
        for _, req in ipairs(self.plan.withdraws) do
            local reqCount = math.floor(req.count or 0)
            if reqCount > 0 then
                local res = StorageNetwork2.withdrawReturningItems(
                        s.terminalObj, req.zone, req.key, reqCount, inv
                )
                if res and (res.withdrawnWeight or 0) > 0 then
                    withdrawnWeight = withdrawnWeight + (tonumber(res.withdrawnWeight) or 0)
                end
                if req.isKeep and res and res.items then
                    for _, wItem in ipairs(res.items) do
                        table.insert(s.borrowedFromVault, {
                            item = wItem,
                            sourceZone = req.zone,
                        })
                    end
                end
            end
        end
    end
    if withdrawnWeight > 0 and StorageNetwork2 then
        if s.wirelessItem then
            StorageNetwork2.drainWirelessBattery(s.wirelessItem, withdrawnWeight)
        end
        StorageNetwork2.drainTerminalBackupBattery(s.terminalObj, withdrawnWeight)
    end

    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
        SN2TerminalWindow.instance:refreshData()
    end

    -- Enqueue vanilla handcraft action now that items are in player inventory
    local enqueueOk = SN2CraftWindow.enqueueSingleHandcraft(s)
    if not enqueueOk then
        SN2CraftWindow.onCraftError(s, "HANDCRAFT_FAILED")
    end
end

function SN2CraftStepPrepareAction:new(character, session)
    local o = ISBaseTimedAction.new(self, character)
    o.session = session
    o.stopOnWalk = true
    o.stopOnRun = true
    o.maxTime = 1
    return o
end

-- ============================================================
-- Timed Action 2: Return Tools & Outputs after Durability Deduction
-- ============================================================

SN2CraftReturnToolsAction = ISBaseTimedAction:derive("SN2CraftReturnToolsAction")

function SN2CraftReturnToolsAction:isValid()
    return true
end

function SN2CraftReturnToolsAction:start()
    self:setActionAnim("Loot")
    if self.session and self.session.terminalObj and SN2TransferFlicker and SN2TransferFlicker.start then
        if #(self.session.borrowedFromVault or {}) > 0 then
            SN2TransferFlicker.start(
                self.session.terminalObj,
                math.max(1.0, self.maxTime / 30.0),
                "BOTH",
                self.session.wirelessItem ~= nil
            )
        end
    end
end

function SN2CraftReturnToolsAction:stop()
    ISBaseTimedAction.stop(self)
    if SN2CraftWindow.activeSession == self.session then
        SN2CraftWindow.activeSession = nil
    end
    SN2CraftWindow.markInstanceDirty()
end

function SN2CraftReturnToolsAction:perform()
    ISBaseTimedAction.perform(self)
    SN2CraftWindow.executeToolReturns(self.session)
    if SN2CraftWindow.activeSession == self.session then
        SN2CraftWindow.activeSession = nil
    end
    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
        SN2TerminalWindow.instance:refreshData()
    end
end

function SN2CraftReturnToolsAction:new(character, session)
    local o = ISBaseTimedAction.new(self, character)
    o.session = session
    o.stopOnWalk = false
    o.stopOnRun = false
    local borrowCount = (session and session.borrowedFromVault and #session.borrowedFromVault) or 0
    local realCount = (session and session.realToolOrigins and #session.realToolOrigins) or 0
    if borrowCount > 0 then
        o.maxTime = SN2CraftUtils.calcPrepTicks(borrowCount)
    elseif realCount > 0 then
        o.maxTime = 12
    else
        o.maxTime = 1
    end
    return o
end

-- ============================================================
-- Timed Action 3: Autonomous Background Smart Workbench Jobs
-- Runs independently of player actions/movement at 1x speed,
-- animates workbench robotic arm & sparks, awards full XP.
-- ============================================================

SN2WorkbenchJobManager = SN2WorkbenchJobManager or {}
SN2WorkbenchJobManager.jobs = SN2WorkbenchJobManager.jobs or {}
SN2WorkbenchJobManager.mpJobs = SN2WorkbenchJobManager.mpJobs or {}
SN2WorkbenchJobManager.tickHooked = SN2WorkbenchJobManager.tickHooked or false

local function resolveMpJobKeys(terminalObj)
    local keys = {}
    if type(terminalObj) == "string" and terminalObj ~= "" then
        table.insert(keys, "net:" .. terminalObj)
    elseif terminalObj then
        if terminalObj.getModData then
            local md = terminalObj:getModData()
            if md and md.sn2NetworkId and md.sn2NetworkId ~= "" then
                table.insert(keys, "net:" .. tostring(md.sn2NetworkId))
            end
        end
        if terminalObj.getSquare then
            local sq = terminalObj:getSquare()
            if sq then
                table.insert(keys, "pos:" .. tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ()))
            end
        end
    end
    return keys
end

local function matchesCraftStatusWindow(inst, status)
    if not inst or not inst:getIsVisible() or not status then return false end
    if type(inst.terminalObj) == "string" and status.networkId and inst.terminalObj == status.networkId then
        return true
    end
    if inst.terminalObj and inst.terminalObj.getModData then
        local md = inst.terminalObj:getModData()
        if md and md.sn2NetworkId and status.networkId and md.sn2NetworkId == status.networkId then
            return true
        end
    end
    if inst.terminalObj and inst.terminalObj.getSquare and status.tx ~= nil and status.ty ~= nil and status.tz ~= nil then
        local sq = inst.terminalObj:getSquare()
        if sq and sq:getX() == status.tx and sq:getY() == status.ty and sq:getZ() == status.tz then
            return true
        end
    end
    return false
end

function SN2WorkbenchJobManager.onServerJobStatus(status)
    if not status then return end
    local netKey = (status.networkId and status.networkId ~= "") and ("net:" .. tostring(status.networkId)) or nil
    local posKey = (status.tx ~= nil and status.ty ~= nil and status.tz ~= nil)
        and ("pos:" .. tostring(math.floor(status.tx)) .. "," .. tostring(math.floor(status.ty)) .. "," .. tostring(math.floor(status.tz)))
        or nil

    if status.active == true then
        local entry = {
            active = true,
            networkId = tostring(status.networkId or ""),
            tx = status.tx,
            ty = status.ty,
            tz = status.tz,
            recipeName = tostring(status.recipeName or ""),
            ownerUsername = tostring(status.ownerUsername or ""),
            totalCount = math.max(1, math.floor(status.totalCount or 1)),
            completedCount = math.max(0, math.floor(status.completedCount or 0)),
            stepStartedMs = getTimestampMs(),
            stepDurationMs = math.max(150, math.floor(status.stepDurationMs or 500)),
        }
        if netKey then SN2WorkbenchJobManager.mpJobs[netKey] = entry end
        if posKey then SN2WorkbenchJobManager.mpJobs[posKey] = entry end
    else
        if netKey then SN2WorkbenchJobManager.mpJobs[netKey] = nil end
        if posKey then SN2WorkbenchJobManager.mpJobs[posKey] = nil end
        -- Sweep any residual alias keys (e.g. posKey when stop packet only had networkId)
        local targetNet = (status.networkId and status.networkId ~= "") and tostring(status.networkId) or nil
        local toDel = {}
        for k, entry in pairs(SN2WorkbenchJobManager.mpJobs) do
            if entry then
                if (targetNet and entry.networkId == targetNet)
                        or (status.tx ~= nil and status.ty ~= nil and status.tz ~= nil
                            and entry.tx == status.tx and entry.ty == status.ty and entry.tz == status.tz) then
                    table.insert(toDel, k)
                end
            end
        end
        for _, k in ipairs(toDel) do
            SN2WorkbenchJobManager.mpJobs[k] = nil
        end
    end

    local inst = SN2CraftWindow and SN2CraftWindow.instance
    if matchesCraftStatusWindow(inst, status) then
        if status.bannerKey and status.bannerKey ~= "" then
            inst.statusBannerText = sn2Text(status.bannerKey, status.bannerA1, status.bannerA2)
        end
        inst:updateControlStates()
    end
end

local onSN2WorkbenchJobTick

local function hasAnyWorkbenchJobs()
    for _, job in pairs(SN2WorkbenchJobManager.jobs) do
        if job and job.active then
            return true
        end
    end
    return false
end

local function ensureWorkbenchTickHooked()
    if not SN2WorkbenchJobManager.tickHooked then
        Events.OnTick.Add(onSN2WorkbenchJobTick)
        SN2WorkbenchJobManager.tickHooked = true
    end
end

local function unhookWorkbenchTickIfIdle()
    if not hasAnyWorkbenchJobs() and SN2WorkbenchJobManager.tickHooked then
        Events.OnTick.Remove(onSN2WorkbenchJobTick)
        SN2WorkbenchJobManager.tickHooked = false
    end
end

local function setCraftBannerIfMatching(terminalObj, text)
    local inst = SN2CraftWindow and SN2CraftWindow.instance
    if inst and inst:getIsVisible() and inst.terminalObj == terminalObj then
        inst.statusBannerText = text
        inst:updateControlStates()
    end
end

local function isTerminalNetworkWorkbenchReady(terminalObj)
    if not terminalObj then
        return false, "NO_POWER"
    end
    if type(terminalObj) ~= "string" then
        if not terminalObj.getSquare or not terminalObj:getSquare() then
            return false, "NO_POWER"
        end
    else
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            return false, "NO_POWER"
        end
    end
    local st = StorageNetwork2 and StorageNetwork2.inspectTerminalState(terminalObj)
    if not st or not st.valid then
        return false, "NO_POWER"
    end
    if st.conflict then
        return false, "CONFLICT"
    end
    if not st.powered then
        return false, "NO_POWER"
    end
    if type(terminalObj) == "string" and not st.hasWirelessStation then
        return false, "NO_POWER"
    end
    if st.hasWorkbench ~= true then
        return false, "NO_WORKBENCH"
    end
    return true, nil
end

local function executeWorkbenchSingleCraft(job)
    if not job or not job.active or not job.player or not job.terminalObj or not StorageNetwork2 then
        return false, "MISSING_INPUTS"
    end
    local player = job.player
    if (player.isDead and player:isDead()) or not player:getInventory() then
        return false, "MISSING_INPUTS"
    end
    local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(job.recipeName)
    if not craftRecipe then
        return false, "NO_RECIPE"
    end

    local okNet, errReason = isTerminalNetworkWorkbenchReady(job.terminalObj)
    if not okNet then
        return false, errReason
    end

    local realTbl = SN2CraftUtils.collectRealContainersTable(player, job.playerNum)
    local prefs = job.preferredTypes or SN2CraftPanel.getRecipePreferredInputs(player, job.recipeName)
    local plan = StorageNetwork2.planCraftStep(job.terminalObj, player, realTbl, job.recipeName, prefs)
    if not plan or not plan.ok then
        return false, (plan and plan.reason) or "MISSING_INPUTS"
    end

    -- Track original real containers for kept tools already held in bags/crates
    if plan.realToolOrigins then
        for _, rEntry in ipairs(plan.realToolOrigins) do
            if rEntry.item and rEntry.container and not job.seenRealTools[rEntry.item] then
                job.seenRealTools[rEntry.item] = true
                table.insert(job.realToolOrigins, {
                    item = rEntry.item,
                    container = rEntry.container,
                })
            end
        end
    end

    -- Synchronously withdraw exact vault ingredients at craft completion
    local inv = player:getInventory()
    local withdrawnWeight = 0.0
    if plan.withdraws and inv then
        for _, req in ipairs(plan.withdraws) do
            local reqCount = math.floor(req.count or 0)
            if reqCount > 0 then
                local res = StorageNetwork2.withdrawReturningItems(
                        job.terminalObj, req.zone, req.key, reqCount, inv
                )
                if res and (res.withdrawnWeight or 0) > 0 then
                    withdrawnWeight = withdrawnWeight + (tonumber(res.withdrawnWeight) or 0)
                end
                if req.isKeep and res and res.items then
                    for _, wItem in ipairs(res.items) do
                        table.insert(job.borrowedFromVault, {
                            item = wItem,
                            sourceZone = req.zone,
                        })
                    end
                end
            end
        end
    end
    if withdrawnWeight > 0 and StorageNetwork2 then
        if job.wirelessItem then
            StorageNetwork2.drainWirelessBattery(job.wirelessItem, withdrawnWeight)
        end
        StorageNetwork2.drainTerminalBackupBattery(job.terminalObj, withdrawnWeight)
    end

    -- Run vanilla HandcraftLogic (computes XP award, OnCreate hooks, tool durability/uses)
    local postTbl = SN2CraftUtils.collectRealContainersTable(player, job.playerNum)
    local worldObj = (type(job.terminalObj) ~= "string") and job.terminalObj or nil
    local logic = HandcraftLogic.new(player, nil, worldObj)
    logic:setContainers(SN2CraftUtils.toJavaContainerList(postTbl))
    logic:setRecipe(craftRecipe)
    if logic.refresh then
        logic:refresh()
    end

    local manualMap = SN2CraftWindow.buildManualInputsMap(player, craftRecipe, postTbl, prefs)
    if manualMap then
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        for inputIndex, items in pairs(manualMap) do
            local inputScript = craftRecipe:getIOForIndex(inputIndex)
            if inputScript then
                logic:setManualInputsFor(inputScript, items)
            end
        end
        logic:canPerformCurrentRecipe()
    end

    local performed = StorageNetwork2.performHandcraftRecipe(logic, job.grantXp ~= false)
    if not performed then
        SN2CraftWindow.executeToolReturns(job)
        return false, "HANDCRAFT_FAILED"
    end

    local created = ArrayList.new()
    logic:getCreatedOutputItems(created)
    for i = 0, created:size() - 1 do
        local outItem = created:get(i)
        if outItem then
            if job.outputMode == "TERMINAL" and inv then
                inv:AddItem(outItem)
            else
                Actions.addOrDropItem(player, outItem)
            end
        end
    end

    local rData = logic:getRecipeData()
    if rData then
        rData:luaCallOnCreate(player)
        rData:processDestroyAndUsedItems(player)
        if created:size() == 1 and rData.getAllConsumedItems then
            local resItem = created:get(0)
            local modData = resItem and resItem:getModData()
            local usedItems = rData:getAllConsumedItems()
            if modData and usedItems then
                for i = 0, usedItems:size() - 1 do
                    local cItem = usedItems:get(i)
                    if cItem then
                        local ft = cItem:getFullType()
                        modData[ft] = (modData[ft] or 0) + 1
                    end
                end
            end
        end
    end

    -- Route crafted outputs (TERMINAL default vs INVENTORY) & return kept tools
    if job.outputMode == "TERMINAL" and job.terminalObj then
        local ready, _ = isTerminalNetworkWorkbenchReady(job.terminalObj)
        local depositedWeight = 0.0
        for i = 0, created:size() - 1 do
            local outItem = created:get(i)
            if outItem and ready then
                local dRes = StorageNetwork2.depositCraftOutput(job.terminalObj, player, outItem)
                if dRes and dRes.ok and (dRes.itemWeight or 0) > 0 then
                    depositedWeight = depositedWeight + (tonumber(dRes.itemWeight) or 0)
                end
            end
        end
        if depositedWeight > 0 and StorageNetwork2 then
            if job.wirelessItem then
                StorageNetwork2.drainWirelessBattery(job.wirelessItem, depositedWeight)
            end
            StorageNetwork2.drainTerminalBackupBattery(job.terminalObj, depositedWeight)
        end
    end
    SN2CraftWindow.executeToolReturns(job)

    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
        SN2TerminalWindow.instance:refreshData()
    end
    return true, nil
end

function SN2WorkbenchJobManager.getJob(terminalObj)
    if not terminalObj then return nil end
    local job = SN2WorkbenchJobManager.jobs[terminalObj]
    if job and job.active then
        return job
    end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        for _, k in ipairs(resolveMpJobKeys(terminalObj)) do
            local mpJob = SN2WorkbenchJobManager.mpJobs[k]
            if mpJob and mpJob.active then
                return mpJob
            end
        end
    end
    return nil
end

function SN2WorkbenchJobManager.isActiveForTerminal(terminalObj)
    return SN2WorkbenchJobManager.getJob(terminalObj) ~= nil
end

function SN2WorkbenchJobManager.stopJob(terminalObj, bannerText)
    if not terminalObj then return end
    local job = SN2WorkbenchJobManager.jobs[terminalObj]
    SN2WorkbenchJobManager.jobs[terminalObj] = nil
    if job then
        job.active = false
        SN2CraftWindow.executeToolReturns(job)
    end
    if StorageNetwork2 then
        StorageNetwork2.setWorkbenchWorkingAnimation(terminalObj, false, 0)
    end
    if bannerText then
        setCraftBannerIfMatching(terminalObj, bannerText)
    else
        local inst = SN2CraftWindow and SN2CraftWindow.instance
        if inst and inst:getIsVisible() and inst.terminalObj == terminalObj then
            inst:updateControlStates()
        end
    end
    unhookWorkbenchTickIfIdle()
end

function SN2WorkbenchJobManager.stopAll()
    local list = {}
    for termObj, _ in pairs(SN2WorkbenchJobManager.jobs) do
        table.insert(list, termObj)
    end
    for _, termObj in ipairs(list) do
        SN2WorkbenchJobManager.stopJob(termObj, nil)
    end
    unhookWorkbenchTickIfIdle()
end

function SN2WorkbenchJobManager.resetAll()
    SN2WorkbenchJobManager.jobs = {}
    SN2WorkbenchJobManager.mpJobs = {}
    if SN2WorkbenchJobManager.tickHooked then
        Events.OnTick.Remove(onSN2WorkbenchJobTick)
        SN2WorkbenchJobManager.tickHooked = false
    end
end

function SN2WorkbenchJobManager.startJob(player, playerNum, terminalObj, recipeName, preferredTypes, totalCount, outputMode, wirelessItem)
    if not player or not terminalObj or not recipeName then return nil end
    if SN2WorkbenchJobManager.jobs[terminalObj] then
        SN2WorkbenchJobManager.stopJob(terminalObj, nil)
    end
    local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(recipeName)
    if not craftRecipe then return nil end

    local maxTime = SN2CraftUtils.calcWorkbenchMaxTime(player, craftRecipe, terminalObj, "DELEGATED")

    local job = {
        active = true,
        isBackgroundJob = true,
        grantXp = (SN2_IsDelegatedGrantXp and SN2_IsDelegatedGrantXp()) or false,
        player = player,
        playerNum = playerNum or 0,
        terminalObj = terminalObj,
        wirelessItem = wirelessItem,
        recipeName = recipeName,
        preferredTypes = preferredTypes,
        totalCount = math.max(1, math.floor(totalCount or 1)),
        completedCount = 0,
        outputMode = "TERMINAL",
        currentTime = 0,
        maxTime = maxTime,
        animFrame = 1,
        lastAnimMs = getTimestampMs(),
        borrowedFromVault = {},
        realToolOrigins = {},
        seenRealTools = {},
    }

    SN2WorkbenchJobManager.jobs[terminalObj] = job
    ensureWorkbenchTickHooked()
    if StorageNetwork2 then
        StorageNetwork2.setWorkbenchWorkingAnimation(terminalObj, true, 1)
    end
    setCraftBannerIfMatching(terminalObj, sn2Text("UI_SN2_CraftStageDelegate", "1", tostring(job.totalCount)))
    return job
end

onSN2WorkbenchJobTick = function()
    if isGamePaused and isGamePaused() then
        return
    end
    local mult = 1.0
    if GameTime and GameTime.getInstance then
        local gt = GameTime:getInstance()
        if gt and gt.getMultiplier then
            mult = gt:getMultiplier() or 0.0
        end
    end
    if mult <= 0 then
        return
    end

    local now = getTimestampMs()
    local activeList = {}
    for termObj, job in pairs(SN2WorkbenchJobManager.jobs) do
        if job and job.active then
            table.insert(activeList, { termObj = termObj, job = job })
        end
    end

    for _, entry in ipairs(activeList) do
        local termObj = entry.termObj
        local job = entry.job
        local p = job.player
        if not p or (p.isDead and p:isDead()) or not p:getInventory() then
            SN2WorkbenchJobManager.stopJob(termObj, sn2Text("UI_SN2_CraftStopped"))
        else
            if now - (job.lastAnimMs or 0) >= 120 then
                job.lastAnimMs = now
                local okNet, errReason = isTerminalNetworkWorkbenchReady(termObj)
                if not okNet then
                    local msg = (errReason == "CONFLICT" or errReason == "NO_POWER")
                            and sn2Text("UI_SN2_CraftErr_" .. tostring(errReason))
                            or sn2Text("UI_SN2_CraftStopped")
                    SN2WorkbenchJobManager.stopJob(termObj, msg)
                    okNet = false
                end
                if okNet then
                    job.animFrame = ((job.animFrame or 0) % 3) + 1
                    if StorageNetwork2 then
                        StorageNetwork2.setWorkbenchWorkingAnimation(termObj, true, job.animFrame)
                    end
                end
            end

            if job.active then
                job.currentTime = (job.currentTime or 0) + mult
                if job.currentTime >= job.maxTime then
                    local okCraft, errReason = executeWorkbenchSingleCraft(job)
                    if not okCraft then
                        local msg = sn2Text("UI_SN2_CraftErr_" .. tostring(errReason or "MISSING_INPUTS"))
                        SN2WorkbenchJobManager.stopJob(termObj, msg)
                    else
                        job.completedCount = job.completedCount + 1
                        if job.completedCount < job.totalCount then
                            job.currentTime = 0
                            local recipeObj = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(job.recipeName)
                            if recipeObj then
                                job.maxTime = SN2CraftUtils.calcWorkbenchMaxTime(job.player, recipeObj, termObj, "DELEGATED")
                            end
                            setCraftBannerIfMatching(termObj, sn2Text("UI_SN2_CraftStageDelegate",
                                    tostring(job.completedCount + 1), tostring(job.totalCount)))
                        else
                            local doneMsg = sn2Text("UI_SN2_CraftDone",
                                    tostring(job.completedCount), tostring(job.totalCount))
                            SN2WorkbenchJobManager.stopJob(termObj, doneMsg)
                        end
                    end
                end
            end
        end
    end

    unhookWorkbenchTickIfIdle()
end

-- ============================================================
-- Timed Action 3B: Multiplayer Handcraft Action (Server-Authoritative)
-- Plays vanilla recipe anim/sound/duration locally; executes atomically on server.
-- ============================================================

SN2MPHandcraftAction = ISBaseTimedAction:derive("SN2MPHandcraftAction")

function SN2MPHandcraftAction:isValid()
    if not self.session or not self.session.active or not self.craftRecipe then
        return false
    end
    return SN2CraftWindow.isSessionInRangeAndPowered(self.session)
end

function SN2MPHandcraftAction:update()
    if self.session and self.session.terminalObj and type(self.session.terminalObj) ~= "string" then
        self.character:faceThisObject(self.session.terminalObj)
    end
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStageCraft",
                tostring(self.session.completedCount + 1), tostring(self.session.totalCount))
    end
    if self.actionScript then
        self.character:setMetabolicTarget(self.actionScript:getMetabolics())
    else
        self.character:setMetabolicTarget(Metabolics.LightWork)
    end
end

function SN2MPHandcraftAction:start()
    self.session.currentStage = "CRAFT"
    self.session.currentAction = self
    local anim = "Loot"
    if self.actionScript and self.actionScript.getActionAnim then
        anim = self.actionScript:getActionAnim() or "Loot"
    end
    self:setActionAnim(anim)
    self:setOverrideHandModels(nil, nil)
end

function SN2MPHandcraftAction:stop()
    ISBaseTimedAction.stop(self)
    if self.session and self.session.active then
        SN2CraftWindow.onCraftInterrupted(self.session)
    end
end

function SN2MPHandcraftAction:perform()
    ISBaseTimedAction.perform(self)
    local s = self.session
    if not s or not s.active then return end
    SN2CraftWindow.executeMpServerCraftStep(s, "HAND")
end

function SN2MPHandcraftAction:new(character, session, craftRecipe)
    local o = ISBaseTimedAction.new(self, character)
    o.session = session
    o.craftRecipe = craftRecipe
    o.actionScript = craftRecipe and craftRecipe:getTimedActionScript() or nil
    o.stopOnWalk = true
    o.stopOnRun = true
    if character and character.isTimedActionInstant and character:isTimedActionInstant() then
        o.maxTime = 1
    elseif craftRecipe then
        o.maxTime = math.max(1, math.floor((craftRecipe:getTime(character) * 5) + 0.5))
    else
        o.maxTime = 30
    end
    return o
end

-- ============================================================
-- Timed Action 4: Smart Workbench Assist Craft Action
-- Player stands at terminal playing Loot anim; up to 300% speed;
-- earns full recipe XP; workbenches pulse blue & animate sparks.
-- ============================================================

SN2AssistWorkbenchCraftAction = ISBaseTimedAction:derive("SN2AssistWorkbenchCraftAction")

function SN2AssistWorkbenchCraftAction:isValid()
    if not self.session or not self.session.active or not self.craftRecipe then
        return false
    end
    if not SN2CraftWindow.isSessionInRangeAndPowered(self.session) then
        return false
    end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() and type(self.session.terminalObj) == "string" then
        return SN2CraftWindow.instance and SN2CraftWindow.instance.hasWorkbench == true
    end
    local st = StorageNetwork2 and StorageNetwork2.inspectTerminalState(self.session.terminalObj)
    return st and st.hasWorkbench == true
end

function SN2AssistWorkbenchCraftAction:update()
    if self.session and self.session.terminalObj and type(self.session.terminalObj) ~= "string" then
        self.character:faceThisObject(self.session.terminalObj)
    end
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStageAssist",
                tostring(self.session.completedCount + 1), tostring(self.session.totalCount))
    end
    local now = getTimestampMs()
    if now - (self.lastAnimMs or 0) >= 120 then
        self.lastAnimMs = now
        self.animFrame = ((self.animFrame or 0) % 3) + 1
        if self.session and self.session.terminalObj then
            notifyWorkbenchAnim(self.session.terminalObj, true, self.animFrame)
        end
    end
end

function SN2AssistWorkbenchCraftAction:start()
    self.session.currentStage = "ASSIST_CRAFT"
    self.session.currentAction = self
    self.animFrame = 1
    self.lastAnimMs = getTimestampMs()

    if self.session and self.session.terminalObj and type(self.session.terminalObj) ~= "string" then
        self.character:faceThisObject(self.session.terminalObj)
    end
    -- Always play Loot/storage animation in Assist mode so player never looks awkward swinging tools
    self:setActionAnim("Loot")

    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStageAssist",
                tostring(self.session.completedCount + 1), tostring(self.session.totalCount))
    end
    if self.session and self.session.terminalObj then
        notifyWorkbenchAnim(self.session.terminalObj, true, 1)
    end
end

function SN2AssistWorkbenchCraftAction:stop()
    if self.session and self.session.terminalObj then
        notifyWorkbenchAnim(self.session.terminalObj, false, 0)
    end
    ISBaseTimedAction.stop(self)
    if self.session and self.session.active then
        SN2CraftWindow.onCraftInterrupted(self.session)
    end
end

function SN2AssistWorkbenchCraftAction:perform()
    ISBaseTimedAction.perform(self)
    local s = self.session
    if not s or not s.active then
        if s and s.terminalObj then
            notifyWorkbenchAnim(s.terminalObj, false, 0)
        end
        return
    end

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2CraftWindow.executeMpServerCraftStep(s, "ASSIST")
        return
    end

    s.grantXp = true
    local okCraft, errReason = executeWorkbenchSingleCraft(s)
    if not okCraft then
        if s.terminalObj then
            notifyWorkbenchAnim(s.terminalObj, false, 0)
        end
        SN2CraftWindow.onCraftError(s, errReason)
        return
    end

    s.completedCount = s.completedCount + 1
    local nextSt = StorageNetwork2 and StorageNetwork2.inspectTerminalState(s.terminalObj)
    if s.completedCount < s.totalCount
            and SN2CraftWindow.isSessionInRangeAndPowered(s)
            and nextSt and nextSt.hasWorkbench == true then
        local nextAct = SN2AssistWorkbenchCraftAction:new(self.character, s)
        ISTimedActionQueue.add(nextAct)
    else
        s.active = false
        s.currentStage = "DONE"
        if s.terminalObj then
            notifyWorkbenchAnim(s.terminalObj, false, 0)
        end
        if SN2CraftWindow.activeSession == s then
            SN2CraftWindow.activeSession = nil
        end
        if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
            SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftDone",
                    tostring(s.completedCount), tostring(s.totalCount))
            SN2CraftWindow.instance:updateControlStates()
        end
    end
end

function SN2AssistWorkbenchCraftAction:new(character, session)
    local o = ISBaseTimedAction.new(self, character)
    o.session = session
    o.stopOnAim = false
    o.stopOnWalk = true
    o.stopOnRun = true
    o.craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(session.recipeName) or nil
    o.maxTime = SN2CraftUtils.calcWorkbenchMaxTime(character, o.craftRecipe, session.terminalObj, "ASSIST")
    return o
end

-- ============================================================
-- Embedded Crafting Panel UI
-- ============================================================

SN2CraftPanel = ISPanel:derive("SN2CraftPanel")
SN2CraftPanel.instance = nil
SN2CraftPanel.activeSession = nil
SN2CraftWindow = SN2CraftPanel

function SN2CraftWindow.getPreferredOutputMode(player)
    if not player then return "TERMINAL" end
    local md = player:getModData()
    if md and (md.sn2CraftOutputMode == "INVENTORY" or md.sn2CraftOutputMode == "TERMINAL") then
        return md.sn2CraftOutputMode
    end
    return "TERMINAL"
end

function SN2CraftWindow.setPreferredOutputMode(player, mode)
    if not player then return end
    local m = (mode == "INVENTORY") and "INVENTORY" or "TERMINAL"
    player:getModData().sn2CraftOutputMode = m
end

function SN2CraftWindow.getPreferredWorkbenchMode(player)
    if not player then return "ASSIST" end
    local md = player:getModData()
    if md and md.sn2CraftWorkbenchMode == "DELEGATED" then
        return "DELEGATED"
    end
    return "ASSIST"
end

function SN2CraftWindow.setPreferredWorkbenchMode(player, mode)
    if not player then return end
    local m = (mode == "DELEGATED") and "DELEGATED" or "ASSIST"
    player:getModData().sn2CraftWorkbenchMode = m
end

function SN2CraftWindow.markInstanceDirty()
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.needsRefresh = true
    end
end

function SN2CraftWindow.isWorkbenchAnimating(terminalObj)
    if SN2WorkbenchJobManager.isActiveForTerminal(terminalObj) then
        return true
    end
    local s = SN2CraftWindow.activeSession
    return s ~= nil and s.active == true and s.useWorkbench == true and s.terminalObj == terminalObj
end

function SN2CraftWindow.isSessionInRangeAndPowered(session)
    if not session or not session.player or not session.terminalObj or not StorageNetwork2 then return false end
    if session.wirelessItem ~= nil or type(session.terminalObj) == "string" then
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            return false
        end
        if session.wirelessItem ~= nil then
            if SN2_PlayerHasItem and not SN2_PlayerHasItem(session.player, session.wirelessItem) then
                return false
            end
            if StorageNetwork2.getWirelessBatteryLevel(session.wirelessItem) <= 0.0001 then
                return false
            end
        end
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            return true
        end
        local state = StorageNetwork2.inspectTerminalState(session.terminalObj)
        if not state or not state.valid or state.conflict or not state.powered or not state.hasWirelessStation then
            return false
        end
        return true
    end
    local sq = session.terminalObj:getSquare()
    local pSq = session.player:getSquare()
    if not sq or not pSq then return false end
    local maxDist = (SN2_GetInteractRange and (SN2_GetInteractRange() + 0.5)) or 4.5
    local dx = sq:getX() + 0.5 - pSq:getX()
    local dy = sq:getY() + 0.5 - pSq:getY()
    if math.abs(sq:getZ() - pSq:getZ()) > 0 or (dx * dx + dy * dy) > (maxDist * maxDist) then
        return false
    end
    local state = StorageNetwork2.inspectTerminalState(session.terminalObj)
    if not state or not state.valid or state.conflict or not state.powered then
        return false
    end
    return true
end

function SN2CraftWindow.executeToolReturns(session)
    if not session or not session.player then return end
    local player = session.player

    -- 1) Return kept tools borrowed from Terminal back to exact source zone ("NORMAL" or "FRIDGE")
    --    after crafting finishes and deducts durability/uses.
    local allowVaultReturn = false
    if session.terminalObj then
        if session.isBackgroundJob then
            allowVaultReturn = isTerminalNetworkWorkbenchReady(session.terminalObj)
        else
            allowVaultReturn = SN2CraftWindow.isSessionInRangeAndPowered(session)
        end
    end
    if allowVaultReturn and StorageNetwork2 then
        for _, entry in ipairs(session.borrowedFromVault or {}) do
            local item = entry.item
            if item then
                local stillExists = (item:getContainer() ~= nil)
                        or (item:getWorldItem() ~= nil)
                        or (player:getPrimaryHandItem() == item)
                        or (player:getSecondaryHandItem() == item)
                if stillExists then
                    StorageNetwork2.returnCraftToolToZone(session.terminalObj, player, item, entry.sourceZone)
                end
            end
        end
    end
    session.borrowedFromVault = {}

    -- 2) Return kept tools owned by player back to exact original bag/container
    --    if vanilla crafting pulled them out into main inventory.
    for _, entry in ipairs(session.realToolOrigins or {}) do
        local item = entry.item
        local origCont = entry.container
        if item and origCont then
            local curCont = item:getContainer()
            if curCont and curCont ~= origCont and origCont:hasRoomFor(player, item) then
                curCont:Remove(item)
                curCont:setDrawDirty(true)
                origCont:AddItem(item)
                origCont:setDrawDirty(true)
            end
        end
    end
    session.realToolOrigins = {}
end

function SN2CraftWindow.getRecipePreferredInputs(player, recipeName)
    if not player or not recipeName or recipeName == "" then return {} end
    local md = player:getModData()
    local all = md and md.sn2CraftPreferredInputs
    local saved = all and all[recipeName]
    if not saved then return {} end
    local copy = {}
    for k, v in pairs(saved) do
        if type(v) == "string" and v ~= "" then
            copy[tonumber(k) or k] = v
        end
    end
    return copy
end

function SN2CraftWindow.setRecipePreferredInput(player, recipeName, ioIndex, fullTypeOrNil)
    if not player or not recipeName or recipeName == "" or ioIndex == nil then return end
    local md = player:getModData()
    if not md.sn2CraftPreferredInputs then
        md.sn2CraftPreferredInputs = {}
    end
    if not md.sn2CraftPreferredInputs[recipeName] then
        md.sn2CraftPreferredInputs[recipeName] = {}
    end
    local idx = math.floor(ioIndex)
    if fullTypeOrNil and fullTypeOrNil ~= "" then
        md.sn2CraftPreferredInputs[recipeName][idx] = fullTypeOrNil
    else
        md.sn2CraftPreferredInputs[recipeName][idx] = nil
    end
end

function SN2CraftWindow.buildManualInputsMap(player, recipeObj, realTbl, preferredTypes)
    if not player or not recipeObj or not preferredTypes then return nil end
    local hasAny = false
    for _, v in pairs(preferredTypes) do
        if type(v) == "string" and v ~= "" then
            hasAny = true
            break
        end
    end
    if not hasAny then return nil end

    local inputScripts = recipeObj:getInputs()
    if not inputScripts then return nil end

    local manualMap = {}
    local usedItems = {}
    for i = 0, inputScripts:size() - 1 do
        local inputScript = inputScripts:get(i)
        if inputScript and inputScript:getResourceType() == ResourceType.Item then
            local ioIndex = recipeObj:getIndexForIO(inputScript)
            local prefType = preferredTypes[ioIndex] or preferredTypes[tostring(ioIndex)]
            local need = math.max(1, inputScript:getIntAmount())
            if prefType and prefType ~= "" then
                local specific = inputScript:getIntAmount(prefType)
                if specific and specific > 0 then
                    need = specific
                end
            end
            local partial = not inputScript:isItemCount()
            local picked = ArrayList.new()

            for _, cont in ipairs(realTbl or {}) do
                if need <= 0 then break end
                local items = cont:getItems()
                if items then
                    for j = 0, items:size() - 1 do
                        if need <= 0 then break end
                        local it = items:get(j)
                        if it and not usedItems[it]
                                and (not prefType or prefType == "" or it:getFullType() == prefType)
                                and CraftRecipeManager.isItemValidForInputScript(inputScript, it, player)
                                and recipeObj:OnTestItem(it, player) then
                            picked:add(it)
                            usedItems[it] = true
                            if partial and it:getMaxUses() > 1 then
                                need = need - math.max(1, it:getCurrentUses())
                            else
                                need = need - 1
                            end
                        end
                    end
                end
            end
            manualMap[ioIndex] = picked
        end
    end
    return manualMap
end

function SN2CraftWindow.enqueueSingleHandcraft(session)
    if not session or not session.active or not session.player then return false end
    local player = session.player
    local recipeObj = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(session.recipeName)
    if not recipeObj then return false end

    local worldObj = (type(session.terminalObj) ~= "string") and session.terminalObj or nil
    local logic = HandcraftLogic.new(player, nil, worldObj)
    local realTbl = SN2CraftUtils.collectRealContainersTable(player, session.playerNum)
    logic:setContainers(SN2CraftUtils.toJavaContainerList(realTbl))
    logic:setRecipe(recipeObj)
    if logic.refresh then
        logic:refresh()
    end

    local action = ISHandcraftAction.FromLogicMultiple(logic)
    if not action then return false end
    local manualMap = SN2CraftWindow.buildManualInputsMap(player, recipeObj, realTbl, session.preferredTypes)
    if manualMap then
        action.manualInputs = manualMap
    end
    action.force = true

    session.currentStage = "CRAFT"
    session.currentAction = action
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStageCraft",
                tostring(session.completedCount + 1), tostring(session.totalCount))
    end

    local origPerform = action.perform
    function action:perform()
        origPerform(self)
        SN2CraftWindow.onSingleCraftFinished(session, self, logic)
    end

    local origStop = action.stop
    function action:stop()
        origStop(self)
        SN2CraftWindow.onCraftInterrupted(session)
    end

    ISTimedActionQueue.add(action)
    return true
end

function SN2CraftWindow.onSingleCraftFinished(session, action, logic)
    if not session or not session.active then return end
    local player = session.player

    -- Route crafted outputs based on outputMode ("TERMINAL" default vs "INVENTORY")
    if session.outputMode == "TERMINAL" and session.terminalObj and SN2CraftWindow.isSessionInRangeAndPowered(session) then
        local created = ArrayList.new()
        if action and action.logic and action.logic.getCreatedOutputItems then
            action.logic:getCreatedOutputItems(created)
        elseif logic and logic.getCreatedOutputItems then
            logic:getCreatedOutputItems(created)
        end

        local depositedCount = 0
        local depositedWeight = 0.0
        for i = 0, created:size() - 1 do
            local outItem = created:get(i)
            if outItem then
                local res = StorageNetwork2.depositCraftOutput(session.terminalObj, player, outItem)
                if res and res.ok then
                    depositedCount = depositedCount + 1
                    depositedWeight = depositedWeight + (tonumber(res.itemWeight) or 0)
                end
            end
        end
        if depositedWeight > 0 and StorageNetwork2 then
            if session.wirelessItem then
                StorageNetwork2.drainWirelessBattery(session.wirelessItem, depositedWeight)
            end
            StorageNetwork2.drainTerminalBackupBattery(session.terminalObj, depositedWeight)
        end
        if depositedCount > 0 and SN2TransferFlicker and SN2TransferFlicker.start then
            SN2TransferFlicker.start(session.terminalObj, 1.0, "BOTH", session.wirelessItem ~= nil)
        end
    end

    session.completedCount = session.completedCount + 1
    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
        SN2TerminalWindow.instance:refreshData()
    end

    if session.completedCount < session.totalCount and SN2CraftWindow.isSessionInRangeAndPowered(session) then
        local nextPrep = SN2CraftStepPrepareAction:new(player, session)
        ISTimedActionQueue.add(nextPrep)
    else
        session.active = false
        session.currentStage = "RETURN"
        local retAct = SN2CraftReturnToolsAction:new(player, session)
        ISTimedActionQueue.add(retAct)
        if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
            SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftDone",
                    tostring(session.completedCount), tostring(session.totalCount))
        end
    end
end

function SN2CraftWindow.onCraftInterrupted(session)
    if not session then return end
    local wasActive = session.active
    session.active = false
    if wasActive then
        session.currentStage = "RETURN"
        SN2CraftWindow.executeToolReturns(session)
        if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
            SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftStopped")
        end
    end
    if SN2CraftWindow.activeSession == session then
        SN2CraftWindow.activeSession = nil
    end
    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
end

function SN2CraftWindow.executeMpServerCraftStep(session, mode)
    if not session or not session.active then return end
    local payload = SN2Net.buildTargetArgs(session.terminalObj, session.wirelessItem)
    payload.recipeName = session.recipeName
    payload.preferredTypes = session.preferredTypes
    payload.outputMode = session.outputMode or "TERMINAL"
    payload.grantXp = (session.grantXp ~= false)

    SN2Net.request("craftExecuteStep", payload, function(res)
        if not session.active then
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            return
        end
        if not (res and res.ok) then
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            SN2CraftWindow.onCraftError(session, (res and res.reason) or "MISSING_INPUTS")
            return
        end

        session.completedCount = session.completedCount + 1
        ISInventoryPage.renderDirty = true
        SN2CraftWindow.markInstanceDirty()
        if SN2TerminalWindow and SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
            SN2TerminalWindow.instance:refreshData()
        end

        local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(session.recipeName)
        if session.completedCount < session.totalCount
                and craftRecipe
                and SN2CraftWindow.isSessionInRangeAndPowered(session) then
            if mode == "ASSIST" then
                local nextAct = SN2AssistWorkbenchCraftAction:new(session.player, session)
                ISTimedActionQueue.add(nextAct)
            else
                local nextAct = SN2MPHandcraftAction:new(session.player, session, craftRecipe)
                ISTimedActionQueue.add(nextAct)
            end
        else
            session.active = false
            session.currentStage = "DONE"
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            if SN2CraftWindow.activeSession == session then
                SN2CraftWindow.activeSession = nil
            end
            if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
                SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftDone",
                        tostring(session.completedCount), tostring(session.totalCount))
                SN2CraftWindow.instance:updateControlStates()
            end
        end
    end)
end

function SN2CraftWindow.onCraftError(session, reason)
    if not session then return end
    session.active = false
    session.currentStage = "RETURN"
    SN2CraftWindow.executeToolReturns(session)
    if SN2CraftWindow.activeSession == session then
        SN2CraftWindow.activeSession = nil
    end
    if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
        SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftErr_" .. tostring(reason or "MISSING_INPUTS"))
    end
    ISInventoryPage.renderDirty = true
    SN2CraftWindow.markInstanceDirty()
end

function SN2CraftWindow.executeMpServerCraftStep(session, mode)
    if not session or not session.active then return end
    local payload = SN2Net.buildTargetArgs(session.terminalObj, session.wirelessItem)
    payload.recipeName = session.recipeName
    payload.preferredTypes = session.preferredTypes
    payload.outputMode = session.outputMode or "TERMINAL"
    payload.grantXp = (session.grantXp ~= false)

    SN2Net.request("craftExecuteStep", payload, function(res)
        if not session.active then
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            return
        end
        if not (res and res.ok) then
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            SN2CraftWindow.onCraftError(session, (res and res.reason) or "MISSING_INPUTS")
            return
        end

        session.completedCount = session.completedCount + 1
        ISInventoryPage.renderDirty = true
        SN2CraftWindow.markInstanceDirty()
        if SN2TerminalWindow and SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
            SN2TerminalWindow.instance:refreshData()
        end

        local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(session.recipeName)
        if session.completedCount < session.totalCount
                and craftRecipe
                and SN2CraftWindow.isSessionInRangeAndPowered(session) then
            if mode == "ASSIST" then
                local nextAct = SN2AssistWorkbenchCraftAction:new(session.player, session)
                ISTimedActionQueue.add(nextAct)
            else
                local nextAct = SN2MPHandcraftAction:new(session.player, session, craftRecipe)
                ISTimedActionQueue.add(nextAct)
            end
        else
            session.active = false
            session.currentStage = "DONE"
            if mode == "ASSIST" and session.terminalObj then
                notifyWorkbenchAnim(session.terminalObj, false, 0)
            end
            if SN2CraftWindow.activeSession == session then
                SN2CraftWindow.activeSession = nil
            end
            if SN2CraftWindow.instance and SN2CraftWindow.instance:getIsVisible() then
                SN2CraftWindow.instance.statusBannerText = sn2Text("UI_SN2_CraftDone",
                        tostring(session.completedCount), tostring(session.totalCount))
                SN2CraftWindow.instance:updateControlStates()
            end
        end
    end)
end

-- ============================================================
-- Window Creation & Layout
-- ============================================================

function SN2CraftWindow:initialise()
    ISPanel.initialise(self)
end

function SN2CraftWindow:createChildren()
    ISPanel.createChildren(self)

    -- Mode info strip label handled in render(); filter row controls below
    self.searchEntry = ISTextEntryBox:new("", 10, 48, 200, 24)
    self.searchEntry:initialise()
    self.searchEntry:instantiate()
    self.searchEntry:setClearButton(true)
    self.searchEntry.onTextChange = function()
        if SN2CraftWindow.instance then
            SN2CraftWindow.instance.searchDebounceMs = getTimestampMs()
            SN2CraftWindow.instance.pendingSearchRefresh = true
        end
    end
    self:addChild(self.searchEntry)

    self.catCombo = ISComboBox:new(220, 48, 150, 24, self, self.onCategoryChange)
    self.catCombo:initialise()
    self:addChild(self.catCombo)

    self.onlyCraftBtn = ISButton:new(380, 48, 110, 24, sn2Text("UI_SN2_CraftOnlyCraftable"), self, self.onToggleOnlyCraftable)
    self.onlyCraftBtn:initialise()
    self:addChild(self.onlyCraftBtn)

    self.refreshBtn = ISButton:new(500, 48, 70, 24, sn2Text("UI_SN2_Refresh"), self, self.onClickRefresh)
    self.refreshBtn:initialise()
    self:addChild(self.refreshBtn)

    -- Left pane: recipe list
    self.recipeList = ISScrollingListBox:new(10, 80, 300, 400)
    self.recipeList:initialise()
    self.recipeList:instantiate()
    self.recipeList.itemheight = 36
    self.recipeList.font = FONT_SMALL
    self.recipeList.drawBorder = true
    self.recipeList.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.96 }
    self.recipeList.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.90 }
    self.recipeList.doDrawItem = function(listbox, y, item, alt)
        return self:drawRecipeRow(listbox, y, item, alt)
    end
    self.recipeList:setOnMouseDownFunction(self, self.onSelectRecipe)
    local origRecipeMouseDown = self.recipeList.onMouseDown
    self.recipeList.onMouseDown = function(lb, x, y)
        local sbW = (lb.vscroll and lb.vscroll:getWidth() > 0) and lb.vscroll:getWidth() or 13
        local w = lb:getWidth()
        if x >= (w - sbW - 28) and x <= (w - sbW - 2) then
            local rowIdx = lb:rowAt(x, y)
            if rowIdx and rowIdx >= 1 and rowIdx <= #lb.items and lb.items[rowIdx] and lb.items[rowIdx].item then
                self:onToggleRecipeFavorite(lb.items[rowIdx].item)
                return true
            end
        end
        return origRecipeMouseDown(lb, x, y)
    end
    self:addChild(self.recipeList)

    -- Right pane: inputs list (top-middle of right pane)
    self.inputList = ISScrollingListBox:new(320, 175, 420, 180)
    self.inputList:initialise()
    self.inputList:instantiate()
    self.inputList.itemheight = 36
    self.inputList.font = FONT_SMALL
    self.inputList.drawBorder = true
    self.inputList.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.96 }
    self.inputList.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.90 }
    self.inputList.doDrawItem = function(listbox, y, item, alt)
        return self:drawInputRow(listbox, y, item, alt)
    end
    self.inputList:setOnMouseDownFunction(self, self.onClickInputRow)
    self:addChild(self.inputList)

    -- Smart Workbench work mode toggle buttons (shown only when Smart Workbench is connected)
    self.wbAssistBtn = ISButton:new(320, 390, 140, 24, sn2Text("UI_SN2_CraftModeAssistBtn"), self, self.onSelectWbModeAssist)
    self.wbAssistBtn:initialise()
    self:addChild(self.wbAssistBtn)

    self.wbDelegateBtn = ISButton:new(470, 390, 140, 24, sn2Text("UI_SN2_CraftModeDelegateBtn"), self, self.onSelectWbModeDelegate)
    self.wbDelegateBtn:initialise()
    self:addChild(self.wbDelegateBtn)

    -- Output destination mutually exclusive toggle buttons
    self.outInvBtn = ISButton:new(320, 420, 140, 24, sn2Text("UI_SN2_CraftOutInventory"), self, self.onSelectOutputInventory)
    self.outInvBtn:initialise()
    self:addChild(self.outInvBtn)

    self.outTermBtn = ISButton:new(470, 420, 140, 24, sn2Text("UI_SN2_CraftOutTerminal"), self, self.onSelectOutputTerminal)
    self.outTermBtn:initialise()
    self:addChild(self.outTermBtn)

    -- Quantity & start controls
    self.qtyMinusBtn = ISButton:new(320, 460, 28, 26, "-", self, self.onQtyMinus)
    self.qtyMinusBtn:initialise()
    self:addChild(self.qtyMinusBtn)

    self.qtyBox = ISTextEntryBox:new("1", 352, 460, 48, 26)
    self.qtyBox:initialise()
    self.qtyBox:instantiate()
    self.qtyBox:setOnlyNumbers(true)
    self.qtyBox.onTextChange = function()
        if SN2CraftWindow.instance then
            SN2CraftWindow.instance:clampQtyFromBox()
        end
    end
    self:addChild(self.qtyBox)

    self.qtyPlusBtn = ISButton:new(404, 460, 28, 26, "+", self, self.onQtyPlus)
    self.qtyPlusBtn:initialise()
    self:addChild(self.qtyPlusBtn)

    self.qtyMaxBtn = ISButton:new(436, 460, 46, 26, "MAX", self, self.onQtyMax)
    self.qtyMaxBtn:initialise()
    self:addChild(self.qtyMaxBtn)

    self.startBtn = ISButton:new(492, 460, 140, 26, sn2Text("UI_SN2_CraftStartBtn"), self, self.onClickStartOrStop)
    self.startBtn:initialise()
    self:addChild(self.startBtn)

    self:layoutChildren()
end

function SN2CraftWindow:layoutChildren()
    local w = self:getWidth()
    local h = self:getHeight()
    local pad = 10
    local gap = 6
    local fontH = getFontH(FONT_SMALL)
    local medFontH = getFontH(FONT_MEDIUM)
    local ctrlH = math.max(26, fontH + 10)

    self.smallFontH = fontH
    self.medFontH = medFontH
    self.ctrlH = ctrlH

    local topBarY = 6
    local filterY = topBarY + fontH + 6

    local onlyW = math.max(96, measureW(sn2Text("UI_SN2_CraftOnlyCraftable")) + 20)
    local refW = math.max(60, measureW(sn2Text("UI_SN2_Refresh")) + 18)
    local catW = math.min(180, math.max(120, math.floor(w * 0.22)))
    local searchW = math.max(110, w - pad * 2 - catW - onlyW - refW - gap * 3)

    self.searchEntry:setX(pad)
    self.searchEntry:setY(filterY)
    self.searchEntry:setWidth(searchW)
    self.searchEntry:setHeight(ctrlH)

    self.catCombo:setX(pad + searchW + gap)
    self.catCombo:setY(filterY)
    self.catCombo:setWidth(catW)
    self.catCombo:setHeight(ctrlH)

    self.onlyCraftBtn:setX(pad + searchW + gap + catW + gap)
    self.onlyCraftBtn:setY(filterY)
    self.onlyCraftBtn:setWidth(onlyW)
    self.onlyCraftBtn:setHeight(ctrlH)

    self.refreshBtn:setX(w - pad - refW)
    self.refreshBtn:setY(filterY)
    self.refreshBtn:setWidth(refW)
    self.refreshBtn:setHeight(ctrlH)

    local bodyY = filterY + ctrlH + 8
    local bodyH = math.max(180, h - bodyY - pad)
    local leftW = math.max(210, math.floor((w - pad * 2 - 10) * 0.43))
    local rightX = pad + leftW + 10
    local rightW = math.max(260, w - rightX - pad)

    self.recipeList:setX(pad)
    self.recipeList:setY(bodyY)
    self.recipeList:setWidth(leftW)
    self.recipeList:setHeight(bodyH)
    self.recipeList.itemheight = math.max(46, fontH * 2 + 14)

    -- Right pane bottom controls calculated from bottom upward so nothing overlaps
    local actionRowH = math.max(28, fontH + 10)
    local actionRowY = h - pad - actionRowH
    local progH = math.max(22, fontH + 6)
    local progY = actionRowY - progH - 6
    local outRowH = ctrlH
    local outRowY = progY - outRowH - 6

    -- Helper to lay out a labeled pair of toggle buttons upward from a bottom Y bound
    local function layoutButtonPair(labelText, btn1, btn2, rowBottomY)
        local rowY = rowBottomY - outRowH
        local lW = measureW(labelText) + 8
        local b1W = measureW(btn1.title or "") + 18
        local b2W = measureW(btn2.title or "") + 18
        local singleRow = (lW + b1W + b2W + gap <= rightW)
        if singleRow then
            local availW = rightW - lW - gap
            local w1 = math.max(b1W, math.floor(availW * 0.5))
            if w1 > availW - b2W then
                w1 = math.max(84, availW - b2W)
            end
            btn1:setX(rightX + lW)
            btn1:setY(rowY)
            btn1:setWidth(w1)
            btn1:setHeight(outRowH)

            btn2:setX(rightX + lW + w1 + gap)
            btn2:setY(rowY)
            btn2:setWidth(rightW - lW - w1 - gap)
            btn2:setHeight(outRowH)
            return rightX, rowY + math.floor((outRowH - fontH) / 2), rowY
        else
            local w1 = math.floor((rightW - gap) * 0.5)
            btn1:setX(rightX)
            btn1:setY(rowY)
            btn1:setWidth(w1)
            btn1:setHeight(outRowH)

            btn2:setX(rightX + w1 + gap)
            btn2:setY(rowY)
            btn2:setWidth(rightW - w1 - gap)
            btn2:setHeight(outRowH)
            local lblY = rowY - fontH - 4
            return rightX, lblY, lblY
        end
    end

    local outLabelText = sn2Text("UI_SN2_CraftOutLabel")
    self.outLabelX, self.outLabelY, self.outSectionTopY = layoutButtonPair(
            outLabelText, self.outTermBtn, self.outInvBtn, progY - 6
    )

    local aboveBtnsTopY = self.outSectionTopY
    local wbModeLabelText = sn2Text("UI_SN2_CraftModeLabel")
    if self.hasWorkbench and self.wbAssistBtn and self.wbDelegateBtn then
        self.wbAssistBtn:setVisible(true)
        self.wbDelegateBtn:setVisible(true)
        self.wbModeLabelX, self.wbModeLabelY, aboveBtnsTopY = layoutButtonPair(
                wbModeLabelText, self.wbAssistBtn, self.wbDelegateBtn, self.outSectionTopY - 6
        )
    else
        if self.wbAssistBtn then self.wbAssistBtn:setVisible(false) end
        if self.wbDelegateBtn then self.wbDelegateBtn:setVisible(false) end
        self.wbModeLabelX = nil
        self.wbModeLabelY = nil
    end

    local outputPreviewH = math.max(36, fontH + 14)
    local outputPreviewY = aboveBtnsTopY - outputPreviewH - 6
    local headerDetailH = math.max(76, medFontH + fontH * 2 + 18)
    local inputListY = bodyY + headerDetailH + 6
    local inputListH = math.max(72, outputPreviewY - inputListY - 6)

    self.inputList:setX(rightX)
    self.inputList:setY(inputListY)
    self.inputList:setWidth(rightW)
    self.inputList:setHeight(inputListH)
    self.inputList.itemheight = math.max(46, fontH * 2 + 14)

    local minusW = math.max(28, ctrlH)
    local boxW = math.max(44, measureW("8888") + 16)
    local plusW = math.max(28, ctrlH)
    local maxW = math.max(46, measureW("MAX") + 16)
    local startW = math.max(96, rightW - minusW - boxW - plusW - maxW - gap * 4)

    self.qtyMinusBtn:setX(rightX)
    self.qtyMinusBtn:setY(actionRowY)
    self.qtyMinusBtn:setWidth(minusW)
    self.qtyMinusBtn:setHeight(actionRowH)

    self.qtyBox:setX(rightX + minusW + gap)
    self.qtyBox:setY(actionRowY)
    self.qtyBox:setWidth(boxW)
    self.qtyBox:setHeight(actionRowH)

    self.qtyPlusBtn:setX(rightX + minusW + boxW + gap * 2)
    self.qtyPlusBtn:setY(actionRowY)
    self.qtyPlusBtn:setWidth(plusW)
    self.qtyPlusBtn:setHeight(actionRowH)

    self.qtyMaxBtn:setX(rightX + minusW + boxW + plusW + gap * 3)
    self.qtyMaxBtn:setY(actionRowY)
    self.qtyMaxBtn:setWidth(maxW)
    self.qtyMaxBtn:setHeight(actionRowH)

    self.startBtn:setX(rightX + minusW + boxW + plusW + maxW + gap * 4)
    self.startBtn:setY(actionRowY)
    self.startBtn:setWidth(startW)
    self.startBtn:setHeight(actionRowH)

    self.topBarY = topBarY
    self.rightPaneX = rightX
    self.rightPaneY = bodyY
    self.rightPaneW = rightW
    self.headerDetailH = headerDetailH
    self.outputPreviewY = outputPreviewY
    self.outputPreviewH = outputPreviewH
    self.outLabelText = outLabelText
    self.wbModeLabelText = wbModeLabelText
    self.progY = progY
    self.progH = progH
    self.layoutVersion = (self.layoutVersion or 0) + 1
    syncListScrollbar(self.recipeList)
    syncListScrollbar(self.inputList)
    self:rebuildRenderCache()
end

function SN2CraftWindow:onResize()
    ISPanel.onResize(self)
    self:layoutChildren()
end

-- ============================================================
-- Data Refresh, Cache & Selection
-- ============================================================

function SN2CraftWindow:rebuildRenderCache()
    local w = self:getWidth()
    local pad = 10
    local rw = self.rightPaneW or 300
    local fontH = self.smallFontH or getFontH(FONT_SMALL)

    local cache = {
        statsText = "",
        statsX = w - pad,
        modeFit = "",
        detailFound = false,
        headerIcon = nil,
        headerTitle = "",
        headerMeta = "",
        headerMetaCol = { r = 0.68, g = 0.78, b = 0.88 },
        headerSkills = "",
        headerSkillsCol = { r = 0.45, g = 0.88, b = 0.56 },
        emptyPrompt = fitTextToWidth(sn2Text("UI_SN2_CraftSelectPrompt"), rw - 24, FONT_SMALL),
        outIcon = nil,
        outText = "",
        outCol = { r = 0.56, g = 0.60, b = 0.66 },
    }

    local statsW = 0
    if self.recipeSummary then
        cache.statsText = sn2Text("UI_SN2_CraftStats",
                tostring(math.floor(self.recipeSummary.totalCount or 0)),
                tostring(math.floor(self.recipeSummary.craftableCount or 0)),
                string.format("%.1f", self.recipeSummary.elapsedMs or 0))
        statsW = measureW(cache.statsText, FONT_SMALL) + 12
        cache.statsX = w - pad - measureW(cache.statsText, FONT_SMALL)
    end
    local player = getSpecificPlayer(self.playerNum)
    local wbMode = SN2CraftWindow.getPreferredWorkbenchMode(player)
    local effMult = self.hasWorkbench and SN2CraftUtils.calcWorkbenchEfficiency(self.workbenchCount, wbMode) or 1.0
    local effPct = tostring(math.floor(effMult * 100 + 0.5)) .. "%"
    local maxBenches = (SN2_GetMaxWorkbenches and SN2_GetMaxWorkbenches()) or 1
    local curBenches = math.floor(self.workbenchCount or 0)

    if self.hasWorkbench then
        if wbMode == "DELEGATED" then
            cache.modeFit = fitTextToWidth(
                    sn2Text("UI_SN2_CraftModeDelegateBanner", tostring(curBenches), tostring(maxBenches), effPct),
                    math.max(80, w - pad * 2 - statsW), FONT_SMALL)
            cache.modeCol = { r = 0.45, g = 0.86, b = 0.98 }
        else
            cache.modeFit = fitTextToWidth(
                    sn2Text("UI_SN2_CraftModeAssistBanner", tostring(curBenches), tostring(maxBenches), effPct),
                    math.max(80, w - pad * 2 - statsW), FONT_SMALL)
            cache.modeCol = { r = 0.38, g = 0.95, b = 0.62 }
        end
    else
        cache.modeFit = fitTextToWidth(
                sn2Text("UI_SN2_CraftModeBase", "100%"),
                math.max(80, w - pad * 2 - statsW), FONT_SMALL)
        cache.modeCol = { r = 0.82, g = 0.82, b = 0.86 }
    end

    local d = self.selectedDetail
    if d and d.found then
        cache.detailFound = true
        cache.headerIcon = SN2CraftUtils.resolveRecipeIcon(d.recipeName, d.firstOutputFullType)
        local iconSize = math.min(48, (self.headerDetailH or 76) - 16)
        local textMaxW = math.max(80, rw - iconSize - 24)
        cache.headerIconSize = iconSize
        cache.headerTextX = iconSize + 16
        cache.headerTitle = fitTextToWidth(d.displayName or d.recipeName, textMaxW, FONT_MEDIUM)

        local sec = (((d.timeVal or 0) * 5.0) / effMult) / 30.0
        local metaLine = sn2Text("UI_SN2_CraftTimeSec", string.format("%.1f", sec))
        if not d.learned then
            metaLine = metaLine .. " | " .. sn2Text("UI_SN2_CraftNotLearned")
        elseif not d.skillOk then
            metaLine = metaLine .. " | " .. sn2Text("UI_SN2_CraftSkillMissing")
        else
            metaLine = metaLine .. " | " .. sn2Text("UI_SN2_CraftMaxBatch", tostring(math.floor(d.maxCrafts or 0)))
        end
        cache.headerMeta = fitTextToWidth(metaLine, textMaxW, FONT_SMALL)
        if not d.learned or not d.skillOk then
            cache.headerMetaCol = { r = 0.96, g = 0.42, b = 0.42 }
        end

        if d.skills and #d.skills > 0 then
            local sParts = {}
            for _, sk in ipairs(d.skills) do
                table.insert(sParts, string.format("%s Lv.%d/%d",
                        tostring(sk.perkName), math.floor(sk.currentLevel or 0), math.floor(sk.requiredLevel or 0)))
            end
            cache.headerSkills = fitTextToWidth(table.concat(sParts, "  "), textMaxW, FONT_SMALL)
            cache.headerSkillsCol = d.skillOk and { r = 0.45, g = 0.88, b = 0.56 } or { r = 0.95, g = 0.48, b = 0.48 }
        end

        if d.outputs and #d.outputs > 0 then
            local out0 = d.outputs[1]
            cache.outIcon = SN2CraftUtils.resolveItemIcon(out0.fullType)
            local rawOut = sn2Text("UI_SN2_CraftOutputLine",
                    tostring(out0.displayName or out0.fullType),
                    tostring(math.floor(out0.amount or 1)))
            cache.outText = fitTextToWidth(rawOut, math.max(80, rw - 52), FONT_SMALL)
            cache.outCol = { r = 0.48, g = 0.92, b = 0.65 }
        else
            cache.outText = fitTextToWidth(sn2Text("UI_SN2_CraftNoOutput"), math.max(80, rw - 20), FONT_SMALL)
        end
    end

    self.renderCache = cache
end

function SN2CraftWindow:refreshRecipes(preserveSelection)
    local player = getSpecificPlayer(self.playerNum)
    if not player or not self.terminalObj or not StorageNetwork2 then return end

    local searchText = self.searchEntry and self.searchEntry:getInternalText() or ""
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local gen = (self._craftQueryGen or 0) + 1
        self._craftQueryGen = gen
        local payload = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
        payload.search = searchText
        payload.category = self.categoryFilter or "ALL"
        payload.onlyCraftable = self.onlyCraftable == true

        SN2Net.request("craftQuery", payload, function(res)
            if SN2CraftWindow.instance ~= self or not self:getIsVisible() or self._craftQueryGen ~= gen then
                return
            end
            if res and res.ok == false and res.reason == "NOT_MEMBER" then
                local p = getSpecificPlayer(self.playerNum)
                if p and p.Say then p:Say(sn2Text("UI_SN2_NotMember")) end
                if SN2TerminalWindow and SN2TerminalWindow.instance then
                    SN2TerminalWindow.instance:close()
                end
                return
            end
            if res and res.activeJob and SN2WorkbenchJobManager and SN2WorkbenchJobManager.onServerJobStatus then
                SN2WorkbenchJobManager.onServerJobStatus(res.activeJob)
            end
            self:applyCraftQueryResponse(res, preserveSelection)
        end)
        return
    end

    local realTbl = SN2CraftUtils.collectRealContainersTable(player, self.playerNum)
    local res = StorageNetwork2.queryCraftRecipes(
            self.terminalObj,
            player,
            realTbl,
            searchText,
            self.categoryFilter or "ALL",
            self.onlyCraftable
    )
    self:applyCraftQueryResponse(res, preserveSelection)
end

function SN2CraftWindow:applyCraftQueryResponse(res, preserveSelection)

    local prevHasBench = self.hasWorkbench
    self.recipeSummary = res
    self.hasWorkbench = (res and res.hasWorkbench == true)
    self.workbenchCount = math.floor((res and res.workbenchCount) or 0)
    if prevHasBench ~= self.hasWorkbench then
        self:layoutChildren()
    end
    local prevKey = preserveSelection and self.selectedRecipeName or nil

    -- Rebuild category combo while keeping current selection
    if self.catCombo then
        local curCat = self.categoryFilter or "ALL"
        local favCount = math.floor((res and res.favoriteCount) or 0)
        self.catCombo:clear()
        self.catCombo:addOptionWithData(sn2Text("UI_SN2_CraftCatFav", tostring(favCount)), "FAVOURITES")
        self.catCombo:addOptionWithData(sn2Text("UI_SN2_CraftCatAll"), "ALL")
        if res and res.categories then
            for _, catRaw in ipairs(res.categories) do
                self.catCombo:addOptionWithData(translateCraftCategory(catRaw), tostring(catRaw))
            end
        end
        self.catCombo:selectData(curCat)
    end

    self.recipeList:clear()
    local restoreIndex = 1
    local isMP = SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()
    if res and res.recipes then
        for idx, row in ipairs(res.recipes) do
            if isMP and row.recipeName and row.recipeName ~= "" and ScriptManager and ScriptManager.instance then
                local rObj = ScriptManager.instance:getCraftRecipe(row.recipeName)
                if rObj and rObj.getTranslationName then
                    local loc = rObj:getTranslationName()
                    if loc and loc ~= "" then
                        row.displayName = loc
                    end
                end
            end
            self.recipeList:addItem(row.displayName or row.recipeName, row)
            if prevKey and row.recipeName == prevKey then
                restoreIndex = idx
            end
        end
    end

    if #self.recipeList.items > 0 then
        self.recipeList.selected = restoreIndex
        local chosen = self.recipeList.items[restoreIndex]
        if chosen and chosen.item then
            self.selectedRecipeName = chosen.item.recipeName
            self:refreshDetail()
        end
    else
        self.selectedRecipeName = nil
        self.selectedDetail = nil
        self.inputList:clear()
        syncListScrollbar(self.inputList)
        self:rebuildRenderCache()
    end

    syncListScrollbar(self.recipeList)
    self:updateControlStates()
end

function SN2CraftWindow:refreshDetail()
    local player = getSpecificPlayer(self.playerNum)
    if not player or not self.terminalObj or not self.selectedRecipeName or not StorageNetwork2 then
        self.selectedDetail = nil
        self.inputList:clear()
        syncListScrollbar(self.inputList)
        self:rebuildRenderCache()
        return
    end

    local prefs = SN2CraftPanel.getRecipePreferredInputs(player, self.selectedRecipeName)
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local gen = (self._craftDetailGen or 0) + 1
        self._craftDetailGen = gen
        local payload = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
        payload.recipeName = self.selectedRecipeName
        payload.preferredTypes = prefs

        SN2Net.request("craftDetail", payload, function(detail)
            if SN2CraftWindow.instance ~= self or not self:getIsVisible() or self._craftDetailGen ~= gen then
                return
            end
            self:applyCraftDetailResponse(detail)
        end)
        return
    end

    local realTbl = SN2CraftUtils.collectRealContainersTable(player, self.playerNum)
    local detail = StorageNetwork2.getCraftRecipeDetail(
            self.terminalObj,
            player,
            realTbl,
            self.selectedRecipeName,
            prefs
    )
    self:applyCraftDetailResponse(detail)
end

function SN2CraftWindow:applyCraftDetailResponse(detail)
    if detail and detail.found and SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local function locItem(ft, fallback)
            if ft and ft ~= "" then
                if getItemNameFromFullType then
                    local n = getItemNameFromFullType(ft)
                    if n and n ~= "" and n ~= ft then return n end
                end
                if ScriptManager and ScriptManager.instance then
                    local si = ScriptManager.instance:FindItem(ft)
                    if si and si.getDisplayName then
                        local n = si:getDisplayName()
                        if n and n ~= "" then return n end
                    end
                end
            end
            return fallback
        end
        if detail.recipeName and detail.recipeName ~= "" and ScriptManager and ScriptManager.instance then
            local rObj = ScriptManager.instance:getCraftRecipe(detail.recipeName)
            if rObj and rObj.getTranslationName then
                local loc = rObj:getTranslationName()
                if loc and loc ~= "" then detail.displayName = loc end
            end
        end
        if detail.outputs then
            for _, out in ipairs(detail.outputs) do
                if out and out.fullType then
                    out.displayName = locItem(out.fullType, out.displayName)
                end
            end
        end
        if detail.inputs then
            for _, inp in ipairs(detail.inputs) do
                if inp then
                    if inp.selectedFullType then
                        inp.selectedDisplayName = locItem(inp.selectedFullType, inp.selectedDisplayName)
                    end
                    if inp.candidates then
                        for _, cand in ipairs(inp.candidates) do
                            if cand and cand.fullType then
                                cand.displayName = locItem(cand.fullType, cand.displayName)
                            end
                        end
                    end
                    if inp.candidates and #inp.candidates == 1 and inp.candidates[1].displayName then
                        inp.label = inp.candidates[1].displayName
                    elseif inp.selectedDisplayName and inp.selectedDisplayName ~= "" then
                        inp.label = inp.selectedDisplayName
                    end
                end
            end
        end
    end
    self.selectedDetail = detail
    if detail and detail.hasWorkbench ~= nil then
        local prevHasBench = self.hasWorkbench
        self.hasWorkbench = (detail.hasWorkbench == true)
        self.workbenchCount = math.floor((detail.workbenchCount) or 0)
        if prevHasBench ~= self.hasWorkbench then
            self:layoutChildren()
        end
    end

    self.inputList:clear()
    if detail and detail.found and detail.inputs then
        for _, inp in ipairs(detail.inputs) do
            if not inp.ignoredSubScript then
                self.inputList:addItem(inp.label or "", inp)
            end
        end
    end

    local maxC = math.max(1, math.floor((detail and detail.maxCrafts) or 1))
    if self.craftQty > maxC then
        self.craftQty = maxC
        self.qtyBox:setText(tostring(self.craftQty))
    elseif self.craftQty < 1 then
        self.craftQty = 1
        self.qtyBox:setText("1")
    end

    syncListScrollbar(self.inputList)
    self:rebuildRenderCache()
    self:updateControlStates()
end

function SN2CraftWindow:updateControlStates()
    local player = getSpecificPlayer(self.playerNum)
    local wbMode = SN2CraftWindow.getPreferredWorkbenchMode(player)
    local lockTermOnly = (self.hasWorkbench == true and wbMode == "DELEGATED")
    local outMode = lockTermOnly and "TERMINAL" or SN2CraftWindow.getPreferredOutputMode(player)
    local bgJob = SN2WorkbenchJobManager.getJob(self.terminalObj)
    local busy = (bgJob ~= nil) or (SN2CraftWindow.activeSession ~= nil and SN2CraftWindow.activeSession.active)

    if self.wbAssistBtn and self.wbDelegateBtn then
        if wbMode == "DELEGATED" then
            self.wbDelegateBtn:setEnable(true)
            self.wbDelegateBtn.backgroundColor = { r = 0.14, g = 0.34, b = 0.48, a = 0.96 }
            self.wbDelegateBtn.borderColor = { r = 0.42, g = 0.82, b = 0.98, a = 1.0 }
            self.wbAssistBtn:setEnable(not busy)
            self.wbAssistBtn.backgroundColor = busy and { r = 0.10, g = 0.10, b = 0.12, a = 0.55 } or { r = 0.13, g = 0.13, b = 0.15, a = 0.88 }
            self.wbAssistBtn.borderColor = busy and { r = 0.24, g = 0.24, b = 0.28, a = 0.45 } or { r = 0.32, g = 0.32, b = 0.36, a = 0.85 }
        else
            self.wbAssistBtn:setEnable(true)
            self.wbAssistBtn.backgroundColor = { r = 0.14, g = 0.42, b = 0.26, a = 0.95 }
            self.wbAssistBtn.borderColor = { r = 0.35, g = 0.82, b = 0.52, a = 1.0 }
            self.wbDelegateBtn:setEnable(not busy)
            self.wbDelegateBtn.backgroundColor = busy and { r = 0.10, g = 0.10, b = 0.12, a = 0.55 } or { r = 0.13, g = 0.13, b = 0.15, a = 0.88 }
            self.wbDelegateBtn.borderColor = busy and { r = 0.24, g = 0.24, b = 0.28, a = 0.45 } or { r = 0.32, g = 0.32, b = 0.36, a = 0.85 }
        end
    end

    if self.onlyCraftBtn then
        if self.onlyCraftable then
            self.onlyCraftBtn.backgroundColor = { r = 0.14, g = 0.42, b = 0.24, a = 0.95 }
            self.onlyCraftBtn.borderColor = { r = 0.35, g = 0.80, b = 0.48, a = 1.0 }
        else
            self.onlyCraftBtn.backgroundColor = { r = 0.15, g = 0.15, b = 0.17, a = 0.92 }
            self.onlyCraftBtn.borderColor = { r = 0.38, g = 0.38, b = 0.42, a = 0.90 }
        end
    end

    if self.outInvBtn and self.outTermBtn then
        self.outTermBtn:setEnable(true)
        if lockTermOnly then
            self.outTermBtn.backgroundColor = { r = 0.14, g = 0.42, b = 0.26, a = 0.95 }
            self.outTermBtn.borderColor = { r = 0.35, g = 0.82, b = 0.52, a = 1.0 }
            self.outInvBtn:setEnable(false)
            self.outInvBtn.backgroundColor = { r = 0.10, g = 0.10, b = 0.12, a = 0.55 }
            self.outInvBtn.borderColor = { r = 0.24, g = 0.24, b = 0.28, a = 0.45 }
        elseif outMode == "INVENTORY" then
            self.outInvBtn:setEnable(true)
            self.outInvBtn.backgroundColor = { r = 0.22, g = 0.22, b = 0.26, a = 0.96 }
            self.outInvBtn.borderColor = { r = 0.72, g = 0.72, b = 0.78, a = 1.0 }
            self.outTermBtn.backgroundColor = { r = 0.13, g = 0.13, b = 0.15, a = 0.88 }
            self.outTermBtn.borderColor = { r = 0.32, g = 0.32, b = 0.36, a = 0.85 }
        else
            self.outInvBtn:setEnable(true)
            self.outTermBtn.backgroundColor = { r = 0.14, g = 0.42, b = 0.26, a = 0.95 }
            self.outTermBtn.borderColor = { r = 0.35, g = 0.82, b = 0.52, a = 1.0 }
            self.outInvBtn.backgroundColor = { r = 0.13, g = 0.13, b = 0.15, a = 0.88 }
            self.outInvBtn.borderColor = { r = 0.32, g = 0.32, b = 0.36, a = 0.85 }
        end
    end

    if self.startBtn then
        if busy then
            self.startBtn:setTitle(sn2Text("UI_SN2_CraftStopBtn"))
            self.startBtn:setEnable(true)
            self.startBtn.backgroundColor = { r = 0.58, g = 0.16, b = 0.16, a = 0.95 }
            self.startBtn.borderColor = { r = 0.90, g = 0.35, b = 0.35, a = 1.0 }
        else
            local canCraft = self.selectedDetail and self.selectedDetail.found and self.selectedDetail.craftable
            self.startBtn:setTitle(sn2Text("UI_SN2_CraftStartBtn"))
            self.startBtn:setEnable(canCraft == true)
            if canCraft then
                self.startBtn.backgroundColor = { r = 0.16, g = 0.46, b = 0.24, a = 0.95 }
                self.startBtn.borderColor = { r = 0.36, g = 0.85, b = 0.48, a = 1.0 }
            else
                self.startBtn.backgroundColor = { r = 0.16, g = 0.17, b = 0.19, a = 0.8 }
                self.startBtn.borderColor = { r = 0.30, g = 0.32, b = 0.36, a = 0.7 }
            end
        end
    end
end

-- ============================================================
-- Control Callbacks
-- ============================================================

function SN2CraftWindow:saveCraftPrefs()
    if SN2UIState and SN2UIState.setSection then
        SN2UIState.setSection("craft", {
            onlyCraftable = self.onlyCraftable == true,
            categoryFilter = self.categoryFilter or "ALL",
        })
    end
end

function SN2CraftWindow:onCategoryChange()
    if not self.catCombo then return end
    local data = self.catCombo:getOptionData(self.catCombo.selected)
    self.categoryFilter = data or "ALL"
    self:saveCraftPrefs()
    self:refreshRecipes(true)
end

function SN2CraftWindow:onToggleOnlyCraftable()
    self.onlyCraftable = not self.onlyCraftable
    self:saveCraftPrefs()
    self:refreshRecipes(true)
end

function SN2CraftWindow:onClickRefresh()
    self:refreshRecipes(true)
end

function SN2CraftWindow:onToggleRecipeFavorite(row)
    if not row or not row.recipeName or not StorageNetwork2 or not StorageNetwork2.toggleCraftFavorite then return end
    local player = getSpecificPlayer(self.playerNum)
    if not player then return end
    local nowFav = StorageNetwork2.toggleCraftFavorite(player, row.recipeName)
    row.favorite = (nowFav == true)
    if self.recipeSummary then
        local delta = row.favorite and 1 or -1
        self.recipeSummary.favoriteCount = math.max(0, math.floor(self.recipeSummary.favoriteCount or 0) + delta)
    end
    if self.categoryFilter == "FAVOURITES" then
        self:refreshRecipes(true)
    elseif self.catCombo and self.catCombo.options and self.catCombo.options[1] then
        local favCount = math.floor((self.recipeSummary and self.recipeSummary.favoriteCount) or 0)
        self.catCombo.options[1].text = sn2Text("UI_SN2_CraftCatFav", tostring(favCount))
    end
end

function SN2CraftWindow:onSelectRecipe(itemData)
    if SN2CraftInputPicker and SN2CraftInputPicker.closeInstance then
        SN2CraftInputPicker.closeInstance()
    end
    if itemData and itemData.recipeName then
        self.selectedRecipeName = itemData.recipeName
        self:refreshDetail()
    end
end

function SN2CraftWindow:onClickInputRow(inp)
    if not inp or not inp.isItemResource or (inp.candidateCount or 0) <= 1 or not inp.candidates then
        if SN2CraftInputPicker and SN2CraftInputPicker.closeInstance then
            SN2CraftInputPicker.closeInstance()
        end
        return
    end
    local idx = self.inputList and self.inputList.selected or 1
    local anchorY = self.inputList:getAbsoluteY() + math.max(0, (idx - 1) * (self.inputList.itemheight or 46) + self.inputList:getYScroll())
    local anchorX = self.inputList:getAbsoluteX()
    SN2CraftInputPicker.openForInput(self, self.selectedRecipeName, inp, anchorX, anchorY)
end

function SN2CraftWindow:onSelectWbModeAssist()
    local bgJob = SN2WorkbenchJobManager.getJob(self.terminalObj)
    local busy = (bgJob ~= nil) or (SN2CraftWindow.activeSession ~= nil and SN2CraftWindow.activeSession.active)
    if busy then
        self:updateControlStates()
        return
    end
    local player = getSpecificPlayer(self.playerNum)
    SN2CraftWindow.setPreferredWorkbenchMode(player, "ASSIST")
    self:rebuildRenderCache()
    self:updateControlStates()
end

function SN2CraftWindow:onSelectWbModeDelegate()
    local bgJob = SN2WorkbenchJobManager.getJob(self.terminalObj)
    local busy = (bgJob ~= nil) or (SN2CraftWindow.activeSession ~= nil and SN2CraftWindow.activeSession.active)
    if busy then
        self:updateControlStates()
        return
    end
    local player = getSpecificPlayer(self.playerNum)
    SN2CraftWindow.setPreferredWorkbenchMode(player, "DELEGATED")
    self:rebuildRenderCache()
    self:updateControlStates()
end

function SN2CraftWindow:onSelectOutputInventory()
    local player = getSpecificPlayer(self.playerNum)
    if self.hasWorkbench and SN2CraftWindow.getPreferredWorkbenchMode(player) == "DELEGATED" then
        self:updateControlStates()
        return
    end
    SN2CraftWindow.setPreferredOutputMode(player, "INVENTORY")
    if SN2CraftWindow.activeSession then
        SN2CraftWindow.activeSession.outputMode = "INVENTORY"
    end
    self:updateControlStates()
end

function SN2CraftWindow:onSelectOutputTerminal()
    local player = getSpecificPlayer(self.playerNum)
    SN2CraftWindow.setPreferredOutputMode(player, "TERMINAL")
    if SN2CraftWindow.activeSession then
        SN2CraftWindow.activeSession.outputMode = "TERMINAL"
    end
    self:updateControlStates()
end

function SN2CraftWindow:clampQtyFromBox()
    local maxC = math.max(1, math.floor((self.selectedDetail and self.selectedDetail.maxCrafts) or 1))
    local n = tonumber(self.qtyBox:getInternalText()) or 1
    n = math.floor(n)
    if n < 1 then n = 1 end
    if n > maxC then n = maxC end
    self.craftQty = n
end

function SN2CraftWindow:onQtyMinus()
    self.craftQty = math.max(1, (self.craftQty or 1) - 1)
    self.qtyBox:setText(tostring(self.craftQty))
end

function SN2CraftWindow:onQtyPlus()
    local maxC = math.max(1, math.floor((self.selectedDetail and self.selectedDetail.maxCrafts) or 1))
    self.craftQty = math.min(maxC, (self.craftQty or 1) + 1)
    self.qtyBox:setText(tostring(self.craftQty))
end

function SN2CraftWindow:onQtyMax()
    local maxC = math.max(1, math.floor((self.selectedDetail and self.selectedDetail.maxCrafts) or 1))
    self.craftQty = maxC
    self.qtyBox:setText(tostring(self.craftQty))
end

function SN2CraftWindow:onClickStartOrStop()
    local player = getSpecificPlayer(self.playerNum)
    if not player or not self.terminalObj then return end

    local existingJob = SN2WorkbenchJobManager.getJob(self.terminalObj)
    if existingJob then
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            local stopArgs = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
            SN2Net.request("wbStop", stopArgs, function(res)
                if res and not res.ok and SN2CraftWindow.instance == self and self:getIsVisible() then
                    self.statusBannerText = sn2Text("UI_SN2_CraftErr_" .. tostring(res.reason or "MISSING_INPUTS"))
                    self:updateControlStates()
                end
            end)
            return
        end
        SN2WorkbenchJobManager.stopJob(self.terminalObj, sn2Text("UI_SN2_CraftStopped"))
        return
    end

    if SN2CraftWindow.activeSession and SN2CraftWindow.activeSession.active then
        local active = SN2CraftWindow.activeSession
        active.active = false
        ISTimedActionQueue.clear(player)
        if active.useWorkbench and active.terminalObj and StorageNetwork2 then
            notifyWorkbenchAnim(active.terminalObj, false, 0)
        end
        SN2CraftWindow.executeToolReturns(active)
        SN2CraftWindow.activeSession = nil
        self.statusBannerText = sn2Text("UI_SN2_CraftStopped")
        self:updateControlStates()
        return
    end

    if not self.selectedDetail or not self.selectedDetail.found or not self.selectedDetail.craftable then
        return
    end

    self:clampQtyFromBox()
    local qty = self.craftQty or 1
    if not self.selectedDetail.allowBatch then
        qty = 1
    end

    if SN2CraftInputPicker and SN2CraftInputPicker.closeInstance then
        SN2CraftInputPicker.closeInstance()
    end

    local termState = StorageNetwork2 and StorageNetwork2.inspectTerminalState(self.terminalObj)
    local useBench = (termState and termState.valid and termState.hasWorkbench == true) or (self.hasWorkbench == true)
    self.hasWorkbench = useBench
    if termState and termState.valid and termState.workbenchCount ~= nil then
        self.workbenchCount = math.floor(termState.workbenchCount or 0)
    end

    local prefs = SN2CraftPanel.getRecipePreferredInputs(player, self.selectedRecipeName)
    local outMode = SN2CraftWindow.getPreferredOutputMode(player)
    local wbMode = SN2CraftWindow.getPreferredWorkbenchMode(player)

    if useBench and wbMode == "DELEGATED" then
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            local wbArgs = SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
            wbArgs.recipeName = self.selectedRecipeName
            wbArgs.preferredTypes = prefs
            wbArgs.totalCount = qty
            SN2Net.request("wbStart", wbArgs, function(res)
                if SN2CraftWindow.instance ~= self or not self:getIsVisible() then return end
                if res and res.ok and res.job then
                    SN2WorkbenchJobManager.onServerJobStatus(res.job)
                else
                    self.statusBannerText = sn2Text("UI_SN2_CraftErr_" .. tostring((res and res.reason) or "MISSING_INPUTS"))
                    self:updateControlStates()
                end
            end)
            return
        end
        SN2WorkbenchJobManager.startJob(player, self.playerNum, self.terminalObj, self.selectedRecipeName, prefs, qty, "TERMINAL", self.wirelessItem)
        self:updateControlStates()
        return
    end

    ISTimedActionQueue.clear(player)
    local session = {
        active = true,
        player = player,
        playerNum = self.playerNum,
        terminalObj = self.terminalObj,
        wirelessItem = self.wirelessItem,
        recipeName = self.selectedRecipeName,
        preferredTypes = prefs,
        totalCount = qty,
        completedCount = 0,
        outputMode = outMode,
        useWorkbench = useBench,
        grantXp = true,
        borrowedFromVault = {},
        realToolOrigins = {},
        seenRealTools = {},
        currentStage = useBench and "ASSIST_CRAFT" or "PREPARE",
        currentAction = nil,
    }
    SN2CraftWindow.activeSession = session

    if useBench then
        self.statusBannerText = sn2Text("UI_SN2_CraftStageAssist", "1", tostring(qty))
        local assistAct = SN2AssistWorkbenchCraftAction:new(player, session)
        ISTimedActionQueue.add(assistAct)
    elseif SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(self.selectedRecipeName)
        if craftRecipe then
            self.statusBannerText = sn2Text("UI_SN2_CraftStageCraft", "1", tostring(qty))
            local mpAct = SN2MPHandcraftAction:new(player, session, craftRecipe)
            ISTimedActionQueue.add(mpAct)
        else
            session.active = false
            SN2CraftWindow.activeSession = nil
        end
    else
        self.statusBannerText = sn2Text("UI_SN2_CraftStagePrep", "1", tostring(qty))
        local prepAction = SN2CraftStepPrepareAction:new(player, session)
        ISTimedActionQueue.add(prepAction)
    end
    self:updateControlStates()
end

-- ============================================================
-- Rendering
-- ============================================================

function SN2CraftWindow:drawRecipeRow(listbox, y, item, alt)
    local h = listbox.itemheight
    local yScroll = listbox:getYScroll()
    if (y + yScroll + h < 0) or (y + yScroll >= listbox:getHeight()) then
        return y + h
    end

    local row = item.item
    local w = listbox:getWidth()
    local fontH = self.smallFontH or 16
    local layoutVer = self.layoutVersion or 0

    if not row._iconLoaded then
        row._iconLoaded = true
        row._iconTex = SN2CraftUtils.resolveRecipeIcon(row.recipeName, row.firstOutputFullType)
    end

    if row._cachedW ~= w or row._layoutVer ~= layoutVer then
        row._cachedW = w
        row._layoutVer = layoutVer

        if row.craftable then
            row._badge = "[OK]"
            row._nameCol = { r = 0.92, g = 0.96, b = 1.0 }
            row._badgeCol = { r = 0.35, g = 0.92, b = 0.48 }
        else
            row._nameCol = { r = 0.58, g = 0.62, b = 0.68 }
            row._badgeCol = { r = 0.82, g = 0.38, b = 0.38 }
            if not row.learned then
                row._badge = "[" .. sn2Text("UI_SN2_CraftBadgeUnlearned") .. "]"
            elseif not row.skillOk then
                row._badge = "[" .. sn2Text("UI_SN2_CraftBadgeSkill") .. "]"
            else
                row._badge = "[" .. sn2Text("UI_SN2_CraftBadgeMissing") .. "]"
            end
        end
        row._badgeW = measureW(row._badge, FONT_SMALL)

        local sbW = (listbox.vscroll and listbox.vscroll:getWidth() > 0) and listbox.vscroll:getWidth() or 13
        local starW = 18
        local starRightMargin = sbW + 6
        local rightMargin = starRightMargin + starW + 6
        local iconSize = math.min(34, h - 10)
        local textX = iconSize + 14
        local maxTextW = math.max(40, w - textX - row._badgeW - rightMargin - 8)
        row._iconSize = iconSize
        row._textX = textX
        row._starSize = starW
        row._starX = w - starRightMargin - starW
        row._rightMargin = rightMargin
        row._titleFit = fitTextToWidth(row.displayName or row.recipeName, maxTextW, FONT_SMALL)

        local subParts = {}
        table.insert(subParts, translateCraftCategory(row.category or "General"))
        if row.usesVault then
            table.insert(subParts, sn2Text("UI_SN2_CraftTagVault"))
        end
        row._subFit = fitTextToWidth(table.concat(subParts, " · "), maxTextW, FONT_SMALL)
    end

    if not self.starTexLoaded then
        self.starTexLoaded = true
        self.starTexEmpty = getTexture("media/ui/MP/mp_ui_star_outline.png") or getTexture("media/ui/inventoryPanes/FavouriteNo.png")
        self.starTexFull = getTexture("media/ui/MP/mp_ui_star.png") or getTexture("media/ui/inventoryPanes/FavouriteYes.png")
    end

    if listbox.selected == item.index then
        listbox:drawRect(0, y, w, h, 0.55, 0.22, 0.22, 0.25)
        listbox:drawRectBorder(0, y, w, h, 0.90, 0.72, 0.72, 0.76)
    elseif alt then
        listbox:drawRect(0, y, w, h, 0.35, 0.10, 0.10, 0.11)
    end

    local iconSize = row._iconSize or 32
    if row._iconTex then
        local iconY = y + math.floor((h - iconSize) / 2)
        listbox:drawTextureScaledAspect(row._iconTex, 6, iconY, iconSize, iconSize, row.craftable and 1.0 or 0.45, 1, 1, 1)
    end

    local textX = row._textX or 46
    local nc = row._nameCol
    local bc = row._badgeCol
    listbox:drawText(row._titleFit or "", textX, y + 4, nc.r, nc.g, nc.b, 1.0, FONT_SMALL)
    listbox:drawText(row._subFit or "", textX, y + 6 + fontH, 0.54, 0.60, 0.68, 0.95, FONT_SMALL)
    listbox:drawText(row._badge or "", w - (row._rightMargin or 45) - (row._badgeW or 24), y + math.floor((h - fontH) / 2), bc.r, bc.g, bc.b, 1.0, FONT_SMALL)

    local sSize = row._starSize or 18
    local sx = row._starX or (w - 40)
    local sy = y + math.floor((h - sSize) / 2)
    if row.favorite then
        if self.starTexFull then
            listbox:drawTextureScaledAspect(self.starTexFull, sx, sy, sSize, sSize, 0.95, 1.0, 0.84, 0.24)
        end
    else
        local hovered = (listbox.mouseoverselected == item.index) and listbox:isMouseOver()
        if self.starTexEmpty then
            listbox:drawTextureScaledAspect(self.starTexEmpty, sx, sy, sSize, sSize, hovered and 0.85 or 0.45, 0.72, 0.78, 0.86)
        end
    end

    return y + h
end

function SN2CraftWindow:drawInputRow(listbox, y, item, alt)
    local h = listbox.itemheight
    local yScroll = listbox:getYScroll()
    if (y + yScroll + h < 0) or (y + yScroll >= listbox:getHeight()) then
        return y + h
    end

    local inp = item.item
    local w = listbox:getWidth()
    local fontH = self.smallFontH or 16
    local layoutVer = self.layoutVersion or 0

    if not inp._iconLoaded then
        inp._iconLoaded = true
        inp._iconTex = SN2CraftUtils.resolveItemIcon(inp.iconFullType)
    end

    if inp._cachedW ~= w or inp._layoutVer ~= layoutVer then
        inp._cachedW = w
        inp._layoutVer = layoutVer

        local need = math.floor(inp.needCount or 1)
        local haveP = math.floor(inp.havePlayer or 0)
        local haveN = math.floor(inp.haveNormal or 0)
        local haveF = math.floor(inp.haveFridge or 0)
        local haveTotal = haveP + haveN + haveF

        inp._cntStr = string.format("%d / %d", haveTotal, need)
        inp._cntW = measureW(inp._cntStr, FONT_SMALL)
        inp._titleCol = inp.satisfied and { r = 0.88, g = 0.96, b = 0.90 } or { r = 0.95, g = 0.48, b = 0.48 }

        local sbW = (listbox.vscroll and listbox.vscroll:getWidth() > 0) and listbox.vscroll:getWidth() or 13
        local rightMargin = sbW + 8
        local iconSize = math.min(34, h - 10)
        local textX = iconSize + 14

        local hasSwitch = inp.isItemResource and ((inp.candidateCount or 0) > 1)
        if hasSwitch then
            inp._hasSwitchBtn = true
            inp._btnLabel = inp.hasExplicitPref and sn2Text("UI_SN2_CraftPinnedTag") or sn2Text("UI_SN2_CraftSwitchHint")
            inp._btnW = math.max(64, measureW(inp._btnLabel, FONT_SMALL) + 16)
            inp._btnH = math.max(22, fontH + 6)
            inp._btnX = w - rightMargin - inp._cntW - 10 - inp._btnW
        else
            inp._hasSwitchBtn = false
            inp._btnW = 0
        end

        local reservedRight = rightMargin + inp._cntW + (hasSwitch and (inp._btnW + 18) or 8)
        local maxTextW = math.max(40, w - textX - reservedRight)
        inp._iconSize = iconSize
        inp._textX = textX
        inp._rightMargin = rightMargin

        local titleRaw = string.format("%s  x%d", tostring(inp.label or ""), need)
        if inp.isKeep then
            titleRaw = titleRaw .. "  [" .. sn2Text("UI_SN2_CraftKeepTag") .. "]"
        end
        inp._titleFit = fitTextToWidth(titleRaw, maxTextW, FONT_SMALL)

        local srcRaw
        if not inp.isItemResource then
            srcRaw = sn2Text("UI_SN2_CraftNeedExternal")
        else
            srcRaw = string.format("%s %d | %s %d | %s %d",
                    sn2Text("UI_SN2_CraftSrcPlayer"), haveP,
                    sn2Text("UI_SN2_CraftSrcNormal"), haveN,
                    sn2Text("UI_SN2_CraftSrcFridge"), haveF)
        end
        inp._srcFit = fitTextToWidth(srcRaw, maxTextW, FONT_SMALL)
    end

    local hovered = (listbox.mouseoverselected == item.index) and listbox:isMouseOver()
    if alt then
        listbox:drawRect(0, y, w, h, 0.35, 0.10, 0.10, 0.11)
    end
    if hovered and inp._hasSwitchBtn then
        listbox:drawRect(0, y, w, h, 0.25, 0.18, 0.18, 0.20)
    end

    local iconSize = inp._iconSize or 32
    if inp._iconTex then
        local iconY = y + math.floor((h - iconSize) / 2)
        listbox:drawTextureScaledAspect(inp._iconTex, 6, iconY, iconSize, iconSize, inp.satisfied and 1.0 or 0.55, 1, 1, 1)
    end

    local textX = inp._textX or 46
    local tc = inp._titleCol
    listbox:drawText(inp._titleFit or "", textX, y + 4, tc.r, tc.g, tc.b, 1.0, FONT_SMALL)
    listbox:drawText(inp._srcFit or "", textX, y + 6 + fontH, 0.64, 0.64, 0.68, 0.95, FONT_SMALL)

    if inp._hasSwitchBtn then
        local bx = inp._btnX
        local bw = inp._btnW
        local bh = inp._btnH
        local by = y + math.floor((h - bh) / 2)
        if inp.hasExplicitPref then
            listbox:drawRect(bx, by, bw, bh, hovered and 0.95 or 0.85, 0.16, 0.42, 0.26)
            listbox:drawRectBorder(bx, by, bw, bh, 0.95, 0.36, 0.82, 0.52)
        else
            listbox:drawRect(bx, by, bw, bh, hovered and 0.95 or 0.88, hovered and 0.24 or 0.17, hovered and 0.24 or 0.17, hovered and 0.28 or 0.19)
            listbox:drawRectBorder(bx, by, bw, bh, 0.90, hovered and 0.76 or 0.50, hovered and 0.76 or 0.50, hovered and 0.80 or 0.54)
        end
        local bTextW = measureW(inp._btnLabel or "", FONT_SMALL)
        local btx = bx + math.max(4, math.floor((bw - bTextW) / 2))
        local bty = by + math.floor((bh - fontH) / 2)
        listbox:drawText(inp._btnLabel or "", btx, bty, 0.95, 0.95, 0.98, 1.0, FONT_SMALL)
    end

    listbox:drawText(inp._cntStr or "", w - (inp._rightMargin or 21) - (inp._cntW or 20), y + math.floor((h - fontH) / 2), tc.r, tc.g, tc.b, 1.0, FONT_SMALL)

    return y + h
end

function SN2CraftWindow:render()
    ISPanel.render(self)
    local pad = 10
    local fontH = self.smallFontH or 16
    local medFontH = self.medFontH or 20
    local topY = self.topBarY or 28
    local rc = self.renderCache

    if rc then
        local mCol = rc.modeCol or { r = 0.82, g = 0.82, b = 0.86 }
        self:drawText(rc.modeFit or "", pad, topY, mCol.r, mCol.g, mCol.b, 1.0, FONT_SMALL)
        if rc.statsText and rc.statsText ~= "" then
            self:drawText(rc.statsText, rc.statsX or (self:getWidth() - pad), topY, 0.68, 0.68, 0.72, 0.95, FONT_SMALL)
        end
    end

    local rx = self.rightPaneX or 280
    local ry = self.rightPaneY or 80
    local rw = self.rightPaneW or 360
    local hh = self.headerDetailH or 76

    -- Right Pane Detail Header
    self:drawRect(rx, ry, rw, hh, 0.92, 0.06, 0.06, 0.07)
    self:drawRectBorder(rx, ry, rw, hh, 0.90, 0.36, 0.36, 0.40)

    if rc and rc.detailFound then
        local iconSize = rc.headerIconSize or 46
        if rc.headerIcon then
            self:drawTextureScaledAspect(rc.headerIcon, rx + 8, ry + math.floor((hh - iconSize) / 2), iconSize, iconSize, 1.0, 1, 1, 1)
        end
        local tx = rx + (rc.headerTextX or 62)
        self:drawText(rc.headerTitle or "", tx, ry + 5, 0.95, 0.95, 0.96, 1.0, FONT_MEDIUM)
        local mc = rc.headerMetaCol
        self:drawText(rc.headerMeta or "", tx, ry + 7 + medFontH, mc.r, mc.g, mc.b, 1.0, FONT_SMALL)
        if rc.headerSkills and rc.headerSkills ~= "" then
            local sc = rc.headerSkillsCol
            self:drawText(rc.headerSkills, tx, ry + 9 + medFontH + fontH, sc.r, sc.g, sc.b, 1.0, FONT_SMALL)
        end
    elseif rc then
        self:drawText(rc.emptyPrompt or "", rx + 12, ry + math.floor((hh - fontH) / 2), 0.62, 0.62, 0.66, 1.0, FONT_SMALL)
    end

    -- Output preview strip
    local opy = self.outputPreviewY or 360
    local oph = self.outputPreviewH or 36
    self:drawRect(rx, opy, rw, oph, 0.92, 0.06, 0.06, 0.07)
    self:drawRectBorder(rx, opy, rw, oph, 0.90, 0.36, 0.36, 0.40)
    if rc and rc.detailFound then
        local oIconSize = math.min(28, oph - 8)
        local textOffX = 10
        if rc.outIcon then
            self:drawTextureScaledAspect(rc.outIcon, rx + 8, opy + math.floor((oph - oIconSize) / 2), oIconSize, oIconSize, 1.0, 1, 1, 1)
            textOffX = oIconSize + 14
        end
        local oc = rc.outCol
        self:drawText(rc.outText or "", rx + textOffX, opy + math.floor((oph - fontH) / 2), oc.r, oc.g, oc.b, 1.0, FONT_SMALL)
    end

    -- Work mode label (when Smart Workbench is connected)
    if self.hasWorkbench and self.wbModeLabelText and self.wbModeLabelX and self.wbModeLabelY then
        self:drawText(self.wbModeLabelText, self.wbModeLabelX, self.wbModeLabelY, 0.80, 0.80, 0.84, 1.0, FONT_SMALL)
    end

    -- Output mode label
    if self.outLabelText and self.outLabelX and self.outLabelY then
        self:drawText(self.outLabelText, self.outLabelX, self.outLabelY, 0.80, 0.80, 0.84, 1.0, FONT_SMALL)
    end

    -- Progress bar
    local py = self.progY or 442
    local ph = self.progH or 22
    self:drawRect(rx, py, rw, ph, 0.92, 0.06, 0.06, 0.07)
    self:drawRectBorder(rx, py, rw, ph, 0.90, 0.36, 0.36, 0.40)
    local bgJob = SN2WorkbenchJobManager.getJob(self.terminalObj)
    if bgJob and bgJob.totalCount > 0 then
        local subProg = 0.0
        if bgJob.stepStartedMs and bgJob.stepDurationMs then
            subProg = math.min(1.0, math.max(0.0, (getTimestampMs() - bgJob.stepStartedMs) / math.max(1, bgJob.stepDurationMs)))
        else
            subProg = math.min(1.0, math.max(0.0, (bgJob.currentTime or 0) / math.max(1, bgJob.maxTime or 1)))
        end
        local frac = math.min(1.0, math.max(0.0, (bgJob.completedCount + subProg) / bgJob.totalCount))
        self:drawRect(rx + 1, py + 1, math.floor((rw - 2) * frac), ph - 2, 0.90, 0.22, 0.56, 0.78)
        if not self.statusBannerText or self.statusBannerText == "" then
            self.statusBannerText = sn2Text("UI_SN2_CraftStageDelegate",
                    tostring(bgJob.completedCount + 1), tostring(bgJob.totalCount))
        end
    else
        local s = SN2CraftWindow.activeSession
        if s and s.active and s.totalCount > 0 then
            local subProg = 0.0
            if s.currentAction and s.currentAction.getJobDelta then
                subProg = s.currentAction:getJobDelta() or 0.0
            end
            local frac = math.min(1.0, math.max(0.0, (s.completedCount + subProg) / s.totalCount))
            self:drawRect(rx + 1, py + 1, math.floor((rw - 2) * frac), ph - 2, 0.90, 0.22, 0.66, 0.42)
        end
    end
    if self.statusBannerText and self.statusBannerText ~= "" then
        if self.statusBannerRaw ~= self.statusBannerText or self.statusBannerW ~= rw then
            self.statusBannerRaw = self.statusBannerText
            self.statusBannerW = rw
            self.statusBannerFit = fitTextToWidth(self.statusBannerText, rw - 12, FONT_SMALL)
        end
        self:drawText(self.statusBannerFit or "", rx + 6, py + math.floor((ph - fontH) / 2), 0.92, 0.95, 0.98, 1.0, FONT_SMALL)
    end
end

-- ============================================================
-- Embedded Panel Lifecycle
-- ============================================================

function SN2CraftWindow:update()
    ISPanel.update(self)
    local now = getTimestampMs()

    if self.pendingSearchRefresh and (now - (self.searchDebounceMs or 0) >= 180) then
        self.pendingSearchRefresh = false
        self:refreshRecipes(true)
    elseif self.needsRefresh then
        self.needsRefresh = false
        self:refreshRecipes(true)
    end
end

function SN2CraftWindow:new(x, y, width, height, playerNum, terminalObj, wirelessItem)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.playerNum = playerNum
    o.terminalObj = terminalObj
    o.wirelessItem = wirelessItem
    o.backgroundColor = { r = 0.04, g = 0.04, b = 0.05, a = 0.35 }
    o.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.65 }
    local savedCraft = SN2UIState and SN2UIState.getSection and SN2UIState.getSection("craft") or nil
    o.categoryFilter = (savedCraft and type(savedCraft.categoryFilter) == "string" and savedCraft.categoryFilter ~= "") and savedCraft.categoryFilter or "ALL"
    o.onlyCraftable = (savedCraft and savedCraft.onlyCraftable == true) or false
    o.hasWorkbench = false
    o.workbenchCount = 0
    o.craftQty = 1
    o.selectedRecipeName = nil
    o.selectedDetail = nil
    o.statusBannerText = ""
    return o
end

-- ============================================================
-- Floating Alternative Tool / Material Picker Popup
-- ============================================================

SN2CraftInputPicker = ISPanel:derive("SN2CraftInputPicker")
SN2CraftInputPicker.instance = nil

function SN2CraftInputPicker.closeInstance()
    if SN2CraftInputPicker.instance then
        SN2CraftInputPicker.instance:setVisible(false)
        SN2CraftInputPicker.instance:removeFromUIManager()
        SN2CraftInputPicker.instance = nil
    end
end

function SN2CraftInputPicker:createChildren()
    ISPanel.createChildren(self)
    local fontH = getFontH(FONT_SMALL)
    local ctrlH = math.max(24, fontH + 8)
    self.smallFontH = fontH
    self.ctrlH = ctrlH

    local resetW = math.max(70, measureW(sn2Text("UI_SN2_CraftPickerReset")) + 16)
    local closeW = math.max(26, ctrlH)

    self.resetBtn = ISButton:new(self.width - closeW - resetW - 12, 6, resetW, ctrlH, sn2Text("UI_SN2_CraftPickerReset"), self, self.onResetDefault)
    self.resetBtn:initialise()
    self:addChild(self.resetBtn)

    self.closeBtn = ISButton:new(self.width - closeW - 6, 6, closeW, ctrlH, "X", self, function()
        SN2CraftInputPicker.closeInstance()
    end)
    self.closeBtn:initialise()
    self:addChild(self.closeBtn)

    local listY = ctrlH + 12
    self.candList = ISScrollingListBox:new(8, listY, self.width - 16, self.height - listY - 8)
    self.candList:initialise()
    self.candList:instantiate()
    self.candList.itemheight = math.max(44, fontH * 2 + 12)
    self.candList.font = FONT_SMALL
    self.candList.drawBorder = true
    self.candList.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.96 }
    self.candList.borderColor = { r = 0.36, g = 0.36, b = 0.40, a = 0.90 }
    self.candList.doDrawItem = function(listbox, y, item, alt)
        return self:drawCandRow(listbox, y, item, alt)
    end
    self.candList:setOnMouseDownFunction(self, self.onSelectCandidate)
    self:addChild(self.candList)
end

function SN2CraftInputPicker:populate(inp)
    self.candList:clear()
    if inp and inp.candidates then
        for _, cand in ipairs(inp.candidates) do
            self.candList:addItem(cand.displayName or cand.fullType, cand)
        end
    end
    syncListScrollbar(self.candList)
end

function SN2CraftInputPicker:drawCandRow(listbox, y, item, alt)
    local h = listbox.itemheight
    local yScroll = listbox:getYScroll()
    if (y + yScroll + h < 0) or (y + yScroll >= listbox:getHeight()) then
        return y + h
    end

    local c = item.item
    local w = listbox:getWidth()
    local fontH = self.smallFontH or 16
    if not c._iconLoaded then
        c._iconLoaded = true
        c._iconTex = SN2CraftUtils.resolveItemIcon(c.fullType)
    end
    if c._cachedW ~= w then
        c._cachedW = w
        local total = math.floor(c.haveTotal or 0)
        local sbW = (listbox.vscroll and listbox.vscroll:getWidth() > 0) and listbox.vscroll:getWidth() or 13
        local rightPad = sbW + 8
        local iconSize = math.min(32, h - 10)
        local textX = iconSize + 14

        if c.selected then
            c._badge = sn2Text("UI_SN2_CraftPickerSelected")
            c._badgeCol = { r = 0.36, g = 0.94, b = 0.56 }
        elseif total > 0 then
            c._badge = sn2Text("UI_SN2_CraftPickerAvailable", tostring(total))
            c._badgeCol = { r = 0.52, g = 0.84, b = 0.96 }
        else
            c._badge = sn2Text("UI_SN2_CraftPickerNoStock")
            c._badgeCol = { r = 0.54, g = 0.56, b = 0.62 }
        end
        c._badgeW = measureW(c._badge, FONT_SMALL)
        c._iconSize = iconSize
        c._textX = textX
        c._rightPad = rightPad
        local maxW = math.max(40, w - textX - c._badgeW - rightPad - 8)
        c._nameFit = fitTextToWidth(c.displayName or c.fullType, maxW, FONT_SMALL)
        local subStr = string.format("%s %d | %s %d | %s %d",
                sn2Text("UI_SN2_CraftSrcPlayer"), math.floor(c.havePlayer or 0),
                sn2Text("UI_SN2_CraftSrcNormal"), math.floor(c.haveNormal or 0),
                sn2Text("UI_SN2_CraftSrcFridge"), math.floor(c.haveFridge or 0))
        c._subFit = fitTextToWidth(subStr, maxW, FONT_SMALL)
    end

    if c.selected then
        listbox:drawRect(0, y, w, h, 0.36, 0.14, 0.38, 0.24)
        listbox:drawRectBorder(0, y, w, h, 0.80, 0.32, 0.78, 0.48)
    elseif listbox.mouseoverselected == item.index and listbox:isMouseOver() then
        listbox:drawRect(0, y, w, h, 0.28, 0.20, 0.28, 0.38)
    elseif alt then
        listbox:drawRect(0, y, w, h, 0.16, 0.14, 0.16, 0.20)
    end

    local iconSize = c._iconSize or 30
    if c._iconTex then
        local alpha = (math.floor(c.haveTotal or 0) > 0 or c.selected) and 1.0 or 0.45
        listbox:drawTextureScaledAspect(c._iconTex, 6, y + math.floor((h - iconSize) / 2), iconSize, iconSize, alpha, 1, 1, 1)
    end
    local nc = (math.floor(c.haveTotal or 0) > 0 or c.selected) and { r = 0.94, g = 0.97, b = 1.0 } or { r = 0.58, g = 0.60, b = 0.66 }
    local bc = c._badgeCol
    listbox:drawText(c._nameFit or "", c._textX or 44, y + 4, nc.r, nc.g, nc.b, 1.0, FONT_SMALL)
    listbox:drawText(c._subFit or "", c._textX or 44, y + 6 + fontH, 0.60, 0.68, 0.78, 0.95, FONT_SMALL)
    listbox:drawText(c._badge or "", w - (c._rightPad or 21) - (c._badgeW or 30), y + math.floor((h - fontH) / 2), bc.r, bc.g, bc.b, 1.0, FONT_SMALL)
    return y + h
end

function SN2CraftInputPicker:onResetDefault()
    if self.craftPanel and self.recipeName and self.ioIndex ~= nil then
        local player = getSpecificPlayer(self.craftPanel.playerNum)
        SN2CraftWindow.setRecipePreferredInput(player, self.recipeName, self.ioIndex, nil)
        SN2CraftInputPicker.closeInstance()
        self.craftPanel:refreshDetail()
    end
end

function SN2CraftInputPicker:onSelectCandidate(cand)
    if not cand or not cand.fullType then return end
    if self.craftPanel and self.recipeName and self.ioIndex ~= nil then
        local player = getSpecificPlayer(self.craftPanel.playerNum)
        SN2CraftWindow.setRecipePreferredInput(player, self.recipeName, self.ioIndex, cand.fullType)
        SN2CraftInputPicker.closeInstance()
        self.craftPanel:refreshDetail()
    end
end

function SN2CraftInputPicker:render()
    ISPanel.render(self)
    local fontH = self.smallFontH or 16
    self:drawText(sn2Text("UI_SN2_CraftPickerTitle"), 10, 6 + math.floor(((self.ctrlH or 24) - fontH) / 2), 0.90, 0.95, 1.0, 1.0, FONT_SMALL)
end

function SN2CraftInputPicker:new(x, y, width, height, craftPanel, recipeName, ioIndex)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.craftPanel = craftPanel
    o.recipeName = recipeName
    o.ioIndex = ioIndex
    o.backgroundColor = { r = 0.07, g = 0.07, b = 0.08, a = 0.98 }
    o.borderColor = { r = 0.48, g = 0.48, b = 0.52, a = 0.95 }
    return o
end

function SN2CraftInputPicker.openForInput(craftPanel, recipeName, inp, anchorX, anchorY)
    SN2CraftInputPicker.closeInstance()
    if not craftPanel or not inp or not inp.candidates then return end
    local core = getCore()
    local sw = core:getScreenWidth()
    local sh = core:getScreenHeight()
    local fontH = getFontH(FONT_SMALL)
    local rowH = math.max(44, fontH * 2 + 12)
    local w = math.max(330, math.min(440, math.floor(sw * 0.25)))
    local count = #inp.candidates
    local h = math.min(math.floor(sh * 0.55), math.max(150, fontH + 34 + math.min(count, 8) * rowH))
    local x = anchorX - w - 8
    if x < 10 then
        x = math.min(sw - w - 10, anchorX + 18)
    end
    local y = math.max(10, math.min(sh - h - 10, anchorY))

    local picker = SN2CraftInputPicker:new(x, y, w, h, craftPanel, recipeName, inp.ioIndex)
    picker:initialise()
    picker:addToUIManager()
    picker:populate(inp)
    picker:bringToTop()
    SN2CraftInputPicker.instance = picker
end
