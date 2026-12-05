require "TimedActions/ISBaseTimedAction"

-- ============================================================================
-- 0. Shared Sandbox Option Helpers
-- ============================================================================
function SN2_GetSandboxBool(key, fallback)
    local sb = SandboxVars and SandboxVars.StorageNetwork2
    if sb and sb[key] ~= nil then
        return sb[key] == true
    end
    return fallback
end

function SN2_GetSandboxNumber(key, fallback, minVal, maxVal)
    local sb = SandboxVars and SandboxVars.StorageNetwork2
    local v = sb and tonumber(sb[key])
    if v == nil then
        return fallback
    end
    if minVal ~= nil and v < minVal then v = minVal end
    if maxVal ~= nil and v > maxVal then v = maxVal end
    return v
end

function SN2_GetInteractRange()
    return SN2_GetSandboxNumber("TerminalInteractRange", 4.0, 1.5, 15.0)
end

function SN2_GetTransferTimeScale()
    local pct = SN2_GetSandboxNumber("TransferTimePercent", 100, 0, 500)
    return pct / 100.0
end

function SN2_GetMaxWorkbenches()
    return math.floor(SN2_GetSandboxNumber("MaxWorkbenches", 1, 1, 16) + 0.5)
end

function SN2_GetWorkbenchEffPercent()
    return math.floor(SN2_GetSandboxNumber("WorkbenchEfficiencyPercent", 50, 10, 500) + 0.5)
end

function SN2_IsDelegatedGrantXp()
    return SN2_GetSandboxBool("DelegatedGrantXp", false)
end

function SN2_IsWirelessEnabled()
    return SN2_GetSandboxBool("EnableWirelessTerminal", true)
end

function SN2_GetWirelessBatteryDrainPerKg()
    return SN2_GetSandboxNumber("WirelessBatteryDrainPerKg", 0.005, 0.0, 0.1)
end

function SN2_PlayerHasItem(player, item)
    if not player or not item then return false end
    local c = item.getContainer and item:getContainer()
    if not c then return false end
    local inv = player:getInventory()
    if c == inv then return true end
    return c.isInCharacterInventory and c:isInCharacterInventory(player) or false
end

-- ============================================================================
-- 1. Network Blue-Light Flicker Controller (Zero idle overhead)
-- ============================================================================
SN2TransferFlicker = SN2TransferFlicker or {}
SN2TransferFlicker.activeTerminals = SN2TransferFlicker.activeTerminals or {}
SN2TransferFlicker.easterEggTerminals = SN2TransferFlicker.easterEggTerminals or {}
SN2TransferFlicker.tickHooked = SN2TransferFlicker.tickHooked or false
SN2TransferFlicker.lastPulseMs = SN2TransferFlicker.lastPulseMs or 0

local FLICKER_INTERVAL_MS = 140

local function hasAnyActiveFlicker()
    for _, v in pairs(SN2TransferFlicker.activeTerminals) do
        if v then return true end
    end
    for _, v in pairs(SN2TransferFlicker.easterEggTerminals) do
        if v then return true end
    end
    return false
end

local onSN2FlickerTick

local function ensureFlickerTickHooked()
    if not SN2TransferFlicker.tickHooked then
        SN2TransferFlicker.lastPulseMs = getTimestampMs()
        Events.OnTick.Add(onSN2FlickerTick)
        SN2TransferFlicker.tickHooked = true
    end
end

local function unhookFlickerTickIfIdle()
    if not hasAnyActiveFlicker() and SN2TransferFlicker.tickHooked then
        Events.OnTick.Remove(onSN2FlickerTick)
        SN2TransferFlicker.tickHooked = false
    end
end

onSN2FlickerTick = function()
    if not StorageNetwork2 then return end
    local now = getTimestampMs()
    if now - SN2TransferFlicker.lastPulseMs < FLICKER_INTERVAL_MS then
        return
    end
    SN2TransferFlicker.lastPulseMs = now

    local targets = {}
    for termObj, _ in pairs(SN2TransferFlicker.easterEggTerminals) do
        if SN2TransferFlicker.easterEggTerminals[termObj] == true then
            targets[termObj] = "EASTER_EGG"
        end
    end
    for termObj, zoneName in pairs(SN2TransferFlicker.activeTerminals) do
        if zoneName then
            targets[termObj] = zoneName
        end
    end

    local stale = {}
    for termObj, mode in pairs(targets) do
        local sq = termObj and termObj.getSquare and termObj:getSquare()
        if sq then
            StorageNetwork2.pulseNetworkTransferLights(termObj, true, mode)
        else
            table.insert(stale, termObj)
        end
    end
    for _, obj in ipairs(stale) do
        SN2TransferFlicker.activeTerminals[obj] = nil
        SN2TransferFlicker.easterEggTerminals[obj] = nil
    end

    unhookFlickerTickIfIdle()
end

function SN2TransferFlicker.isActive(terminalObj)
    return terminalObj ~= nil and (
        SN2TransferFlicker.activeTerminals[terminalObj] ~= nil
        or SN2TransferFlicker.easterEggTerminals[terminalObj] == true
    )
end

function SN2TransferFlicker.isEasterEggActive(terminalObj)
    return terminalObj ~= nil and SN2TransferFlicker.easterEggTerminals[terminalObj] == true
end

function SN2TransferFlicker.stopEasterEgg(terminalObj)
    if not terminalObj then return end
    SN2TransferFlicker.easterEggTerminals[terminalObj] = nil
    if StorageNetwork2 and not SN2TransferFlicker.activeTerminals[terminalObj] then
        StorageNetwork2.pulseNetworkTransferLights(terminalObj, false, "")
    end
    unhookFlickerTickIfIdle()
end

function SN2TransferFlicker.toggleEasterEgg(terminalObj)
    if not terminalObj or not StorageNetwork2 then return false end
    if SN2TransferFlicker.isEasterEggActive(terminalObj) then
        SN2TransferFlicker.stopEasterEgg(terminalObj)
        return false
    end
    SN2TransferFlicker.easterEggTerminals[terminalObj] = true
    ensureFlickerTickHooked()
    if not SN2TransferFlicker.activeTerminals[terminalObj] then
        StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, "EASTER_EGG")
    end
    return true
end

function SN2TransferFlicker.resetAll()
    SN2TransferFlicker.activeTerminals = {}
    SN2TransferFlicker.easterEggTerminals = {}
    if SN2TransferFlicker.tickHooked then
        Events.OnTick.Remove(onSN2FlickerTick)
        SN2TransferFlicker.tickHooked = false
    end
end

function SN2TransferFlicker.acquire(terminalObj, zoneName)
    if not terminalObj or type(terminalObj) == "string" or not StorageNetwork2 then return end
    local z = zoneName or "NORMAL"
    SN2TransferFlicker.activeTerminals[terminalObj] = z
    ensureFlickerTickHooked()
    StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, z)
end

function SN2TransferFlicker.releaseAll(terminalObj)
    if not terminalObj or type(terminalObj) == "string" then return end
    SN2TransferFlicker.activeTerminals[terminalObj] = nil
    if SN2TransferFlicker.easterEggTerminals[terminalObj] == true then
        if StorageNetwork2 then
            StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, "EASTER_EGG")
        end
        return
    end
    if StorageNetwork2 then
        StorageNetwork2.pulseNetworkTransferLights(terminalObj, false, "")
    end
    unhookFlickerTickIfIdle()
end

function SN2TransferFlicker.releaseIfIdle(character, terminalObj, finishingAction)
    if not terminalObj then return end
    local stillQueued = false
    if character then
        local q = ISTimedActionQueue.getTimedActionQueue(character)
        if q and q.queue then
            for _, act in ipairs(q.queue) do
                if act ~= finishingAction
                    and act.terminalObj == terminalObj
                    and (act.Type == "SN2DepositAction" or act.Type == "SN2WithdrawAction")
                then
                    stillQueued = true
                    break
                end
            end
        end
    end
    if not stillQueued then
        SN2TransferFlicker.releaseAll(terminalObj)
    end
end

-- ============================================================================
-- 2. Vanilla-Matched Transfer Time Formula
-- ============================================================================
function SN2_CalcTransferTime(character, unitWeight, fromSubBag)
    if character and character.isTimedActionInstant and character:isTimedActionInstant() then
        return 1
    end
    local scale = SN2_GetTransferTimeScale()
    if scale <= 0 then
        return 1
    end
    local base = fromSubBag and 120 or 50
    local w = tonumber(unitWeight) or 0.5
    if w > 3.0 then w = 3.0 end
    if w < 0.05 then w = 0.05 end

    local t = base * w * scale
    if character and character.hasTrait and CharacterTrait then
        if CharacterTrait.DEXTROUS and character:hasTrait(CharacterTrait.DEXTROUS) then
            t = t * 0.5
        end
        if CharacterTrait.ALL_THUMBS and character:hasTrait(CharacterTrait.ALL_THUMBS) then
            t = t * 2.0
        end
    end
    if character and character.isWearingAwkwardGloves and character:isWearingAwkwardGloves() then
        t = t * 2.0
    end
    return math.max(1, math.floor(t + 0.5))
end

local function isTerminalValidForTransfer(character, terminalObj, wirelessItem)
    if not StorageNetwork2 or not character or not terminalObj then return false end
    if wirelessItem ~= nil or type(terminalObj) == "string" then
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            return false
        end
        if wirelessItem ~= nil then
            if not SN2_PlayerHasItem(character, wirelessItem) then
                return false
            end
            if StorageNetwork2.getWirelessBatteryLevel(wirelessItem) <= 0.0001 then
                return false
            end
        end
        local st = StorageNetwork2.inspectTerminalState(terminalObj)
        if not st or not st.valid or not st.powered or st.conflict or not st.hasWirelessStation then
            return false
        end
        return true
    end

    local sq = terminalObj:getSquare()
    if not sq then return false end

    local maxDist = SN2_GetInteractRange() + 0.5
    local dx = character:getX() - (sq:getX() + 0.5)
    local dy = character:getY() - (sq:getY() + 0.5)
    local dz = math.abs(character:getZ() - sq:getZ())
    if dz > 0 or (dx * dx + dy * dy) > (maxDist * maxDist) then
        return false
    end

    local st = StorageNetwork2.inspectTerminalState(terminalObj)
    if not st or not st.valid or not st.powered or st.conflict then
        return false
    end
    return true
end

local function cancelPendingSN2Actions(character, terminalObj, currentAction)
    if not character then return end
    local q = ISTimedActionQueue.getTimedActionQueue(character)
    if not q or not q.queue then return end
    local i = 1
    while i <= #q.queue do
        local act = q.queue[i]
        if act ~= currentAction and act.terminalObj == terminalObj
            and (act.Type == "SN2DepositAction" or act.Type == "SN2WithdrawAction")
        then
            table.remove(q.queue, i)
        else
            i = i + 1
        end
    end
end

-- ============================================================================
-- 3. SN2DepositAction (Inventory / Nearby -> Terminal Network)
-- ============================================================================
SN2DepositAction = ISBaseTimedAction:derive("SN2DepositAction")

function SN2DepositAction:isValid()
    if not isTerminalValidForTransfer(self.character, self.terminalObj, self.wirelessItem) then
        return false
    end
    if not self.itemBatch or #self.itemBatch == 0 then
        return false
    end
    for _, it in ipairs(self.itemBatch) do
        local c = it and it:getContainer()
        if c and c:contains(it) and not self.character:isEquipped(it) and not self.character:isAttachedItem(it) then
            return true
        end
    end
    return false
end

function SN2DepositAction:waitToStart()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
        return self.character:shouldBeTurning()
    end
    return false
end

function SN2DepositAction:start()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
    end
    self:setActionAnim("Loot")
    self:setOverrideHandModels(nil, nil)
    self.loopSound = self.character:getEmitter():playSound("RummageInInventory")
    SN2TransferFlicker.acquire(self.terminalObj, self.zoneName)
end

function SN2DepositAction:update()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
    end
    local delta = self:getJobDelta()
    for _, it in ipairs(self.itemBatch) do
        if it then
            it:setJobDelta(delta)
        end
    end
    self.character:setMetabolicTarget(Metabolics.LightWork)
end

function SN2DepositAction:clearBatchJobDelta()
    for _, it in ipairs(self.itemBatch) do
        if it then
            it:setJobDelta(0.0)
        end
    end
end

function SN2DepositAction:stopLoopingSound()
    if self.loopSound then
        self.character:getEmitter():stopOrTriggerSound(self.loopSound)
        self.loopSound = nil
    end
end

function SN2DepositAction:forceCancel()
    self:clearBatchJobDelta()
    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
end

function SN2DepositAction:stop()
    self:clearBatchJobDelta()
    self:stopLoopingSound()
    SN2TransferFlicker.releaseAll(self.terminalObj)
    ISBaseTimedAction.stop(self)
end

function SN2DepositAction:perform()
    self:clearBatchJobDelta()
    self:stopLoopingSound()

    local deposited = 0
    local depositedWeight = 0.0
    local rejectedOverweight = 0
    local lockedReason = nil
    local lastWeightStr = ""

    for _, it in ipairs(self.itemBatch) do
        if it and not self.character:isEquipped(it) and not self.character:isAttachedItem(it) then
            local c = it:getContainer()
            if c and c:contains(it) then
                local res = StorageNetwork2.depositItem(self.terminalObj, self.character, c, it, self.zoneName)
                if res and res.ok then
                    deposited = deposited + 1
                    depositedWeight = depositedWeight + (tonumber(res.itemWeight) or 0)
                elseif res and (res.reason == "ZONE_LOCKED" or res.reason == "NO_CRATES" or res.reason == "CONFLICT" or res.reason == "NO_POWER") then
                    lockedReason = res.reason
                    break
                elseif res and res.reason == "OVERWEIGHT" then
                    rejectedOverweight = rejectedOverweight + 1
                    lastWeightStr = string.format("%.2f / %.1f", res.currentWeight or 0, res.maxWeight or 0)
                    break
                end
            end
        end
    end

    local batteryEmpty = false
    local termBatteryEmpty = false
    if deposited > 0 then
        StorageNetwork2.save()
        if depositedWeight > 0 then
            if self.wirelessItem then
                local dRes = StorageNetwork2.drainWirelessBattery(self.wirelessItem, depositedWeight)
                if dRes and (dRes.remaining or 0) <= 0.0001 then
                    batteryEmpty = true
                end
            end
            local tBatRes = StorageNetwork2.drainTerminalBackupBattery(self.terminalObj, depositedWeight)
            if tBatRes and tBatRes.depleted then
                termBatteryEmpty = true
            end
        end
        if not isServer() then
            self.character:getEmitter():playSound("PutItemInBag")
        end
        ISInventoryPage.renderDirty = true
        if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
            SN2CraftWindow.markInstanceDirty()
        end
    end

    if lockedReason or rejectedOverweight > 0 or batteryEmpty or termBatteryEmpty then
        cancelPendingSN2Actions(self.character, self.terminalObj, self)
    end

    local win = SN2TerminalWindow.instance
    if win and win:getIsVisible() and win.terminalObj == self.terminalObj then
        if batteryEmpty then
            win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty")
        elseif termBatteryEmpty then
            win.statusMessage = getText("UI_SN2_TermBatteryDepleted")
        elseif lockedReason == "ZONE_LOCKED" then
            win.statusMessage = getText("UI_SN2_DepositFridgeLocked")
        elseif lockedReason == "NO_CRATES" then
            win.statusMessage = getText("UI_SN2_DepositNoCrates")
        elseif lockedReason == "CONFLICT" then
            win.statusMessage = getText("UI_SN2_NetworkConflictBanner")
        elseif rejectedOverweight > 0 then
            win.statusMessage = getText("UI_SN2_DepositOverweight", tostring(deposited), tostring(rejectedOverweight), lastWeightStr)
        elseif deposited > 0 then
            win.statusMessage = getText("UI_SN2_DepositDone", tostring(deposited))
        end
        win:refreshData()
    end

    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
    ISBaseTimedAction.perform(self)
end

function SN2DepositAction:new(character, terminalObj, zoneName, itemBatch, maxTime, wirelessItem)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.character = character
    o.terminalObj = terminalObj
    o.zoneName = zoneName or "NORMAL"
    o.itemBatch = itemBatch or {}
    o.maxTime = maxTime or 30
    o.wirelessItem = wirelessItem
    o.stopOnWalk = true
    o.stopOnRun = true
    return o
end

-- ============================================================================
-- 4. SN2WithdrawAction (Terminal Network -> Player Inventory)
-- ============================================================================
SN2WithdrawAction = ISBaseTimedAction:derive("SN2WithdrawAction")

function SN2WithdrawAction:isValid()
    if not isTerminalValidForTransfer(self.character, self.terminalObj, self.wirelessItem) then
        return false
    end
    local info = StorageNetwork2.getWithdrawEntryInfo(self.terminalObj, self.zoneName, self.bucketKey)
    return info and info.exists == true and (info.count or 0) > 0
end

function SN2WithdrawAction:waitToStart()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
        return self.character:shouldBeTurning()
    end
    return false
end

function SN2WithdrawAction:start()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
    end
    self:setActionAnim("Loot")
    self:setOverrideHandModels(nil, nil)
    self.loopSound = self.character:getEmitter():playSound("RummageInInventory")
    SN2TransferFlicker.acquire(self.terminalObj, self.zoneName)
end

function SN2WithdrawAction:update()
    if self.terminalObj and type(self.terminalObj) ~= "string" then
        self.character:faceThisObject(self.terminalObj)
    end
    self.character:setMetabolicTarget(Metabolics.LightWork)
end

function SN2WithdrawAction:stopLoopingSound()
    if self.loopSound then
        self.character:getEmitter():stopOrTriggerSound(self.loopSound)
        self.loopSound = nil
    end
end

function SN2WithdrawAction:forceCancel()
    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
end

function SN2WithdrawAction:stop()
    self:stopLoopingSound()
    SN2TransferFlicker.releaseAll(self.terminalObj)
    ISBaseTimedAction.stop(self)
end

function SN2WithdrawAction:perform()
    self:stopLoopingSound()

    local inv = self.character:getInventory()
    local res = StorageNetwork2.withdraw(self.terminalObj, self.zoneName, self.bucketKey, self.batchCount, inv)
    local w = res and math.floor(res.withdrawn or 0) or 0
    local rem = res and math.floor(res.remaining or 0) or 0
    local ms = res and (res.elapsedMs or 0) or 0

    local batteryEmpty = false
    local termBatteryEmpty = false
    if w > 0 then
        if (res.withdrawnWeight or 0) > 0 then
            if self.wirelessItem then
                local dRes = StorageNetwork2.drainWirelessBattery(self.wirelessItem, res.withdrawnWeight)
                if dRes and (dRes.remaining or 0) <= 0.0001 then
                    batteryEmpty = true
                end
            end
            local tBatRes = StorageNetwork2.drainTerminalBackupBattery(self.terminalObj, res.withdrawnWeight)
            if tBatRes and tBatRes.depleted then
                termBatteryEmpty = true
            end
        end
        if not isServer() then
            self.character:getEmitter():playSound("PutItemInBag")
        end
        ISInventoryPage.renderDirty = true
        if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
            SN2CraftWindow.markInstanceDirty()
        end
    end

    if batteryEmpty or termBatteryEmpty then
        cancelPendingSN2Actions(self.character, self.terminalObj, self)
    end

    local win = SN2TerminalWindow.instance
    if win and win:getIsVisible() and win.terminalObj == self.terminalObj then
        if rem <= 0 then
            win.selectedKeys[self.bucketKey] = nil
        end
        if batteryEmpty then
            win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty")
        elseif termBatteryEmpty then
            win.statusMessage = getText("UI_SN2_TermBatteryDepleted")
        elseif w > 0 then
            win.statusMessage = getText("UI_SN2_WithdrawDone", tostring(w), tostring(rem), string.format("%.2f", ms))
        end
        win:refreshData()
    end

    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
    ISBaseTimedAction.perform(self)
end

function SN2WithdrawAction:new(character, terminalObj, zoneName, bucketKey, batchCount, maxTime, wirelessItem)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.character = character
    o.terminalObj = terminalObj
    o.zoneName = zoneName or "NORMAL"
    o.bucketKey = bucketKey
    o.batchCount = batchCount or 1
    o.maxTime = maxTime or 30
    o.wirelessItem = wirelessItem
    o.stopOnWalk = true
    o.stopOnRun = true
    return o
end

-- ============================================================================
-- 5. Queue Builders (Batch up to 20 light items <= 0.1 weight like vanilla)
-- ============================================================================
function SN2_QueueDeposit(player, terminalObj, itemList, zoneName, wirelessItem)
    if not StorageNetwork2 or not player or not terminalObj or not itemList then return 0 end
    local win = SN2TerminalWindow.instance
    if wirelessItem == nil and win and win.terminalObj == terminalObj then
        wirelessItem = win.wirelessItem
    end

    if wirelessItem ~= nil or type(terminalObj) == "string" then
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessDisabled") end
            return 0
        end
        if wirelessItem ~= nil and StorageNetwork2.getWirelessBatteryLevel(wirelessItem) <= 0.0001 then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty") end
            return 0
        end
    end

    local st = StorageNetwork2.inspectTerminalState(terminalObj)
    if not st or not st.valid or not st.powered then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_CtxNoPowerTip") end
        return 0
    end
    if st.conflict then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_NetworkConflictBanner") end
        return 0
    end
    if (wirelessItem ~= nil or type(terminalObj) == "string") and not st.hasWirelessStation then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessNoStation") end
        return 0
    end

    local zone = zoneName or "NORMAL"
    local maxW = (zone == "FRIDGE") and (st.fridgeMaxWeight or 0) or (st.normalMaxWeight or 0)
    local curW = (zone == "FRIDGE") and (st.fridgeCurrentWeight or 0) or (st.normalCurrentWeight or 0)
    if maxW <= 0 then
        if win and win:getIsVisible() then
            win.statusMessage = (zone == "FRIDGE") and getText("UI_SN2_DepositFridgeLocked") or getText("UI_SN2_DepositNoCrates")
        end
        return 0
    end

    local playerInv = player:getInventory()
    local actionsQueued = 0
    local lightBatch = nil
    local lightFullType = nil
    local lightTime = 15

    local function flushLightBatch()
        if lightBatch and #lightBatch > 0 then
            ISTimedActionQueue.add(SN2DepositAction:new(player, terminalObj, zone, lightBatch, lightTime, wirelessItem))
            actionsQueued = actionsQueued + 1
        end
        lightBatch = nil
        lightFullType = nil
    end

    local simWeight = curW
    local rejected = 0

    for _, it in ipairs(itemList) do
        if it and it ~= wirelessItem and not player:isEquipped(it) and not player:isAttachedItem(it) then
            local c = it:getContainer()
            if c and c:contains(it) then
                local chk = StorageNetwork2.canDepositItem(terminalObj, zone, it)
                local itemW = chk and (chk.itemWeight or 0) or 0
                if chk and not chk.ok and chk.reason ~= "OVERWEIGHT" then
                    if win and win:getIsVisible() then
                        if chk.reason == "ZONE_LOCKED" then win.statusMessage = getText("UI_SN2_DepositFridgeLocked")
                        elseif chk.reason == "NO_CRATES" then win.statusMessage = getText("UI_SN2_DepositNoCrates")
                        end
                    end
                    break
                end

                if simWeight + itemW > maxW + 0.0001 then
                    rejected = rejected + 1
                else
                    simWeight = simWeight + itemW
                    local fromSubBag = (c ~= playerInv) and c:isInCharacterInventory(player)
                    local t = SN2_CalcTransferTime(player, itemW, fromSubBag)
                    local ft = it:getFullType()

                    if itemW <= 0.1 then
                        if lightBatch and lightFullType == ft and #lightBatch < 20 then
                            table.insert(lightBatch, it)
                        else
                            flushLightBatch()
                            lightBatch = { it }
                            lightFullType = ft
                            lightTime = t
                        end
                    else
                        flushLightBatch()
                        ISTimedActionQueue.add(SN2DepositAction:new(player, terminalObj, zone, { it }, t, wirelessItem))
                        actionsQueued = actionsQueued + 1
                    end
                end
            end
        end
    end
    flushLightBatch()

    if win and win:getIsVisible() then
        if actionsQueued > 0 then
            win.statusMessage = getText("UI_SN2_TransferQueuedDeposit", tostring(actionsQueued))
        elseif rejected > 0 then
            win.statusMessage = getText("UI_SN2_DepositOverweight", "0", tostring(rejected), string.format("%.2f / %.1f", curW, maxW))
        end
    end
    return actionsQueued
end

function SN2_QueueWithdraw(player, terminalObj, zoneName, bucketKeys, requestedQtyPerKey, wirelessItem)
    if not StorageNetwork2 or not player or not terminalObj or not bucketKeys then return 0 end
    local win = SN2TerminalWindow.instance
    if wirelessItem == nil and win and win.terminalObj == terminalObj then
        wirelessItem = win.wirelessItem
    end

    if wirelessItem ~= nil or type(terminalObj) == "string" then
        if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessDisabled") end
            return 0
        end
        if wirelessItem ~= nil and StorageNetwork2.getWirelessBatteryLevel(wirelessItem) <= 0.0001 then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty") end
            return 0
        end
    end

    local st = StorageNetwork2.inspectTerminalState(terminalObj)
    if not st or not st.valid or not st.powered then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_CtxNoPowerTip") end
        return 0
    end
    if st.conflict then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_NetworkConflictBanner") end
        return 0
    end
    if (wirelessItem ~= nil or type(terminalObj) == "string") and not st.hasWirelessStation then
        if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessNoStation") end
        return 0
    end

    local zone = zoneName or "NORMAL"
    local actionsQueued = 0

    for _, key in ipairs(bucketKeys) do
        local info = StorageNetwork2.getWithdrawEntryInfo(terminalObj, zone, key)
        if info and info.exists and (info.count or 0) > 0 then
            local avail = math.floor(info.count)
            local req = (requestedQtyPerKey < 0) and avail or math.min(avail, requestedQtyPerKey)
            local unitW = info.unitWeight or 0.5
            local t = SN2_CalcTransferTime(player, unitW, false)
            local batchLimit = (unitW <= 0.1) and 20 or 1

            local left = req
            while left > 0 do
                local take = math.min(left, batchLimit)
                ISTimedActionQueue.add(SN2WithdrawAction:new(player, terminalObj, zone, key, take, t, wirelessItem))
                actionsQueued = actionsQueued + 1
                left = left - take
            end
        end
    end

    if win and win:getIsVisible() and actionsQueued > 0 then
        win.statusMessage = getText("UI_SN2_TransferQueuedWithdraw", tostring(actionsQueued))
    end
    return actionsQueued
end
