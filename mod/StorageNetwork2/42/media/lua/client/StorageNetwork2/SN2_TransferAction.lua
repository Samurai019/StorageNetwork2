require "TimedActions/ISBaseTimedAction"
require "StorageNetwork2/SN2_NetClient"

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

function SN2_PlayerHasItem(player, item)
    if not player or not item then return false end
    local c = item.getContainer and item:getContainer()
    if not c then return false end
    local inv = player:getInventory()
    if c == inv then return true end
    return c.isInCharacterInventory and c:isInCharacterInventory(player) or false
end

function SN2_IsDepositBlockedByEquip(player, item)
    if not player or not item then return true end
    if StorageNetwork2 and StorageNetwork2.isBlockedByEquipment then
        return StorageNetwork2.isBlockedByEquipment(player, item) == true
    end
    return player:isEquipped(item) or player:isAttachedItem(item)
end

-- ============================================================================
-- 1. Network Blue-Light Flicker Controller (Zero idle overhead)
-- ============================================================================
SN2TransferFlicker = SN2TransferFlicker or {}
SN2TransferFlicker.activeTerminals = SN2TransferFlicker.activeTerminals or {}
SN2TransferFlicker.timedTerminals = SN2TransferFlicker.timedTerminals or {}
SN2TransferFlicker.tickHooked = SN2TransferFlicker.tickHooked or false
SN2TransferFlicker.lastPulseMs = SN2TransferFlicker.lastPulseMs or 0

local FLICKER_INTERVAL_MS = 45
local lastTransferSaveMs = 0
local lastTransferUiMs = 0
local lastTransferSoundMs = 0
local lastTransferInvDirtyMs = 0
local lastTransferLoopSoundMs = 0
local lastOverweightSayMs = 0

local function sayOverweightOverhead(character, weightStr)
    if not character or not character.Say then return end
    local now = getTimestampMs()
    if (now - lastOverweightSayMs) < 1500 then return end
    lastOverweightSayMs = now
    character:Say(getText("UI_SN2_OverheadOverweight", tostring(weightStr or "")))
end

local function hasAnyActiveFlicker()
    for _, v in pairs(SN2TransferFlicker.activeTerminals) do
        if v then return true end
    end
    for _, v in pairs(SN2TransferFlicker.timedTerminals) do
        if v then return true end
    end
    return false
end

local function mergeFlickerZone(z1, z2)
    if not z1 then return z2 or "NORMAL" end
    if not z2 then return z1 end
    if z1 == z2 then return z1 end
    return "BOTH"
end

local function isFlickerTargetValid(termObj)
    if type(termObj) == "string" then
        return termObj ~= ""
    end
    return termObj ~= nil and termObj.getSquare ~= nil and termObj:getSquare() ~= nil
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

    local expired = {}
    for termObj, entry in pairs(SN2TransferFlicker.timedTerminals) do
        if entry and now >= (entry.expireMs or 0) then
            table.insert(expired, termObj)
        end
    end
    for _, termObj in ipairs(expired) do
        SN2TransferFlicker.timedTerminals[termObj] = nil
        if not SN2TransferFlicker.activeTerminals[termObj] and isFlickerTargetValid(termObj) then
            StorageNetwork2.pulseNetworkTransferLights(termObj, false, "", false)
            if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
                local tArgs = SN2Net.buildTargetArgs(termObj)
                if tArgs.tx ~= nil and tArgs.ty ~= nil and tArgs.tz ~= nil then
                    SN2Net.notify("pulseLights", {
                        tx = tArgs.tx, ty = tArgs.ty, tz = tArgs.tz,
                        active = false, zone = "", includeWireless = false,
                    })
                end
            end
        end
    end

    local targets = {}
    for termObj, entry in pairs(SN2TransferFlicker.activeTerminals) do
        if entry then
            targets[termObj] = {
                zone = entry.zone or "NORMAL",
                isWireless = entry.isWireless == true,
            }
        end
    end
    for termObj, entry in pairs(SN2TransferFlicker.timedTerminals) do
        if entry then
            local prev = targets[termObj]
            if prev then
                prev.zone = mergeFlickerZone(prev.zone, entry.zone)
                prev.isWireless = prev.isWireless or (entry.isWireless == true)
            else
                targets[termObj] = {
                    zone = entry.zone or "BOTH",
                    isWireless = entry.isWireless == true,
                }
            end
        end
    end

    local stale = {}
    for termObj, mode in pairs(targets) do
        if isFlickerTargetValid(termObj) then
            StorageNetwork2.pulseNetworkTransferLights(termObj, true, mode.zone, mode.isWireless)
        else
            table.insert(stale, termObj)
        end
    end
    for _, obj in ipairs(stale) do
        SN2TransferFlicker.activeTerminals[obj] = nil
        SN2TransferFlicker.timedTerminals[obj] = nil
    end

    unhookFlickerTickIfIdle()
end

function SN2TransferFlicker.isActive(terminalObj)
    if terminalObj == nil then return false end
    if SN2TransferFlicker.activeTerminals[terminalObj] ~= nil
        or SN2TransferFlicker.timedTerminals[terminalObj] ~= nil
    then
        return true
    end
    if type(terminalObj) ~= "string" and terminalObj.getModData then
        local md = terminalObj:getModData()
        local netId = md and md.sn2NetworkId
        if netId and (SN2TransferFlicker.activeTerminals[netId] ~= nil
            or SN2TransferFlicker.timedTerminals[netId] ~= nil)
        then
            return true
        end
    end
    return false
end

local function notifyTransferPulse(terminalObj, active, zone, includeWireless)
    if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then return end
    local targetArgs = SN2Net.buildTargetArgs(terminalObj)
    if targetArgs.tx == nil or targetArgs.ty == nil or targetArgs.tz == nil then return end
    SN2Net.notify("pulseLights", {
        tx = targetArgs.tx,
        ty = targetArgs.ty,
        tz = targetArgs.tz,
        active = active == true,
        zone = tostring(zone or "NORMAL"),
        includeWireless = includeWireless == true,
    })
end

function SN2TransferFlicker.start(terminalObj, durationSec, zoneName, isWireless)
    if not terminalObj or not StorageNetwork2 then return end
    local now = getTimestampMs()
    local durMs = math.max(150, math.floor((tonumber(durationSec) or 1.0) * 1000))
    local z = zoneName or "BOTH"
    local w = (isWireless == true) or (type(terminalObj) == "string")
    local prev = SN2TransferFlicker.timedTerminals[terminalObj]
    local entry
    if prev then
        entry = {
            expireMs = math.max(prev.expireMs or 0, now + durMs),
            zone = mergeFlickerZone(prev.zone, z),
            isWireless = (prev.isWireless == true) or w,
        }
    else
        entry = {
            expireMs = now + durMs,
            zone = z,
            isWireless = w,
        }
    end
    SN2TransferFlicker.timedTerminals[terminalObj] = entry
    ensureFlickerTickHooked()
    StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, entry.zone, entry.isWireless)
    notifyTransferPulse(terminalObj, true, entry.zone, entry.isWireless)
end

function SN2TransferFlicker.resetAll()
    SN2TransferFlicker.activeTerminals = {}
    SN2TransferFlicker.timedTerminals = {}
    if SN2TransferFlicker.tickHooked then
        Events.OnTick.Remove(onSN2FlickerTick)
        SN2TransferFlicker.tickHooked = false
    end
end

function SN2TransferFlicker.acquire(terminalObj, zoneName, isWireless)
    if not terminalObj or not StorageNetwork2 then return end
    local z = zoneName or "NORMAL"
    local w = (isWireless == true) or (type(terminalObj) == "string")
    local prev = SN2TransferFlicker.activeTerminals[terminalObj]
    SN2TransferFlicker.activeTerminals[terminalObj] = {
        zone = z,
        isWireless = w,
    }
    ensureFlickerTickHooked()
    if prev == nil or prev.zone ~= z or prev.isWireless ~= w then
        StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, z, w)
        notifyTransferPulse(terminalObj, true, z, w)
    end
end

function SN2TransferFlicker.releaseAll(terminalObj)
    if not terminalObj then return end
    SN2TransferFlicker.activeTerminals[terminalObj] = nil
    local timed = SN2TransferFlicker.timedTerminals[terminalObj]
    if timed then
        if StorageNetwork2 then
            StorageNetwork2.pulseNetworkTransferLights(terminalObj, true, timed.zone, timed.isWireless)
        end
        notifyTransferPulse(terminalObj, true, timed.zone, timed.isWireless)
        return
    end
    if StorageNetwork2 then
        StorageNetwork2.pulseNetworkTransferLights(terminalObj, false, "", false)
    end
    notifyTransferPulse(terminalObj, false, "", false)
    unhookFlickerTickIfIdle()
end

local function hasQueuedSN2Transfer(character, terminalObj, finishingAction)
    if not character or not terminalObj then return false end
    local q = ISTimedActionQueue.getTimedActionQueue(character)
    if q and q.queue then
        for _, act in ipairs(q.queue) do
            if act ~= finishingAction
                and act.terminalObj == terminalObj
                and (act.Type == "SN2DepositAction" or act.Type == "SN2WithdrawAction")
            then
                return true
            end
        end
    end
    return false
end

function SN2TransferFlicker.releaseIfIdle(character, terminalObj, finishingAction)
    if not terminalObj then return end
    if not hasQueuedSN2Transfer(character, terminalObj, finishingAction) then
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
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            return true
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
        if c and c:contains(it) and not SN2_IsDepositBlockedByEquip(self.character, it) then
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
    local now = getTimestampMs()
    if now - lastTransferLoopSoundMs >= 200 then
        self.loopSound = self.character:getEmitter():playSound("RummageInInventory")
        lastTransferLoopSoundMs = now
    end
    SN2TransferFlicker.acquire(self.terminalObj, self.zoneName, self.wirelessItem ~= nil or type(self.terminalObj) == "string")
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
    self:stopLoopingSound()
    ISInventoryPage.renderDirty = true
    if StorageNetwork2 and StorageNetwork2.saveIfDirty then
        StorageNetwork2.saveIfDirty()
    end
    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
end

function SN2DepositAction:stop()
    self:clearBatchJobDelta()
    self:stopLoopingSound()
    ISInventoryPage.renderDirty = true
    if StorageNetwork2 and StorageNetwork2.saveIfDirty then
        StorageNetwork2.saveIfDirty()
    end
    local win = SN2TerminalWindow.instance
    if win and win:getIsVisible() and win.terminalObj == self.terminalObj then
        win:refreshData()
        lastTransferUiMs = getTimestampMs()
    end
    SN2TransferFlicker.releaseAll(self.terminalObj)
    ISBaseTimedAction.stop(self)
end

function SN2DepositAction:perform()
    local perfT0 = (SN2Perf and SN2Perf.enabled) and getTimestampMs() or nil
    self:clearBatchJobDelta()
    self:stopLoopingSound()

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local eligible = {}
        for _, it in ipairs(self.itemBatch) do
            if it and not SN2_IsDepositBlockedByEquip(self.character, it) then
                local c = it:getContainer()
                if c and c:contains(it) then
                    table.insert(eligible, { item = it, cont = c })
                end
            end
        end

        if #eligible == 0 then
            if not hasQueuedSN2Transfer(self.character, self.terminalObj, self) then
                SN2TransferFlicker.releaseAll(self.terminalObj)
            end
            ISBaseTimedAction.perform(self)
            if perfT0 then SN2Perf.record("transferPerform", getTimestampMs() - perfT0) end
            return
        end

        local character = self.character
        local terminalObj = self.terminalObj
        local wirelessItem = self.wirelessItem
        local zoneName = self.zoneName
        local remaining = #eligible
        local deposited = 0
        local rejectedOverweight = 0
        local lockedReason = nil
        local batteryEmpty = false
        local lastWeightStr = ""
        local baseTarget = SN2Net.buildTargetArgs(terminalObj, wirelessItem)

        for _, entry in ipairs(eligible) do
            local args = {
                tx = baseTarget.tx,
                ty = baseTarget.ty,
                tz = baseTarget.tz,
                netId = baseTarget.netId,
                wirelessItemId = baseTarget.wirelessItemId,
                zone = zoneName,
                itemId = entry.item:getID(),
            }
            local desc = SN2Net.findContainerDescriptor(entry.cont, character)
            args.contX = desc.contX
            args.contY = desc.contY
            args.contZ = desc.contZ
            args.contObjIdx = desc.contObjIdx
            args.contIdx = desc.contIdx

            SN2Net.request("deposit", args, function(res)
                if res and res.ok then
                    deposited = deposited + 1
                    if character and character.isHandItem and character:isHandItem(entry.item) then
                        character:removeFromHands(entry.item)
                    end
                elseif res then
                    if res.reason == "WIRELESS_BATTERY_EMPTY" then
                        batteryEmpty = true
                    elseif res.reason == "ZONE_LOCKED" or res.reason == "NO_CRATES"
                        or res.reason == "CONFLICT" or res.reason == "NO_POWER"
                        or res.reason == "SAFEHOUSE_DENIED" or res.reason == "NOT_MEMBER" then
                        lockedReason = lockedReason or res.reason
                    elseif res.reason == "OVERWEIGHT" then
                        rejectedOverweight = rejectedOverweight + 1
                        lastWeightStr = string.format("%.2f / %.1f", res.currentWeight or 0, res.maxWeight or 0)
                    end
                end

                remaining = remaining - 1
                if remaining > 0 then return end

                if lockedReason or rejectedOverweight > 0 or batteryEmpty then
                    cancelPendingSN2Actions(character, terminalObj, self)
                end
                if rejectedOverweight > 0 then
                    sayOverweightOverhead(character, lastWeightStr)
                end

                local now = getTimestampMs()
                local stillQueued = hasQueuedSN2Transfer(character, terminalObj, self)

                if deposited > 0 then
                    if not isServer() and (not stillQueued or (now - lastTransferSoundMs >= 120)) then
                        character:getEmitter():playSound("PutItemInBag")
                        lastTransferSoundMs = now
                    end
                    if not stillQueued or (now - lastTransferInvDirtyMs >= 180) then
                        ISInventoryPage.renderDirty = true
                        if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
                            SN2CraftWindow.markInstanceDirty()
                        end
                        lastTransferInvDirtyMs = now
                    end
                end

                local win = SN2TerminalWindow.instance
                if win and win:getIsVisible() and win.terminalObj == terminalObj then
                    if batteryEmpty then
                        win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty")
                    elseif lockedReason == "ZONE_LOCKED" then
                        win.statusMessage = getText("UI_SN2_DepositFridgeLocked")
                    elseif lockedReason == "NO_CRATES" then
                        win.statusMessage = getText("UI_SN2_DepositNoCrates")
                    elseif lockedReason == "CONFLICT" then
                        win.statusMessage = getText("UI_SN2_NetworkConflictBanner")
                    elseif lockedReason == "SAFEHOUSE_DENIED" then
                        win.statusMessage = getText("UI_SN2_SafehouseDenied")
                    elseif lockedReason == "NOT_MEMBER" then
                        win.statusMessage = getText("UI_SN2_NotMember")
                    elseif rejectedOverweight > 0 then
                        win.statusMessage = getText("UI_SN2_DepositOverweight", tostring(deposited), tostring(rejectedOverweight), lastWeightStr)
                    elseif deposited > 0 then
                        win.statusMessage = getText("UI_SN2_DepositDone", tostring(deposited))
                    end
                    if not stillQueued or (now - lastTransferUiMs >= 180) then
                        win:refreshData()
                        lastTransferUiMs = now
                    end
                end

                if not stillQueued then
                    SN2TransferFlicker.releaseAll(terminalObj)
                end
            end)
        end

        ISBaseTimedAction.perform(self)
        if perfT0 then
            SN2Perf.record("transferPerform", getTimestampMs() - perfT0)
        end
        return
    end

    local deposited = 0
    local depositedWeight = 0.0
    local rejectedOverweight = 0
    local lockedReason = nil
    local lastWeightStr = ""

    for _, it in ipairs(self.itemBatch) do
        if it and not SN2_IsDepositBlockedByEquip(self.character, it) then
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
    if deposited > 0 and depositedWeight > 0 then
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

    if lockedReason or rejectedOverweight > 0 or batteryEmpty or termBatteryEmpty then
        cancelPendingSN2Actions(self.character, self.terminalObj, self)
    end
    if rejectedOverweight > 0 then
        sayOverweightOverhead(self.character, lastWeightStr)
    end

    local now = getTimestampMs()
    local stillQueued = hasQueuedSN2Transfer(self.character, self.terminalObj, self)

    if deposited > 0 then
        if not stillQueued or (now - lastTransferSaveMs >= 1000) then
            if StorageNetwork2.saveIfDirty then
                StorageNetwork2.saveIfDirty()
            else
                StorageNetwork2.save()
            end
            lastTransferSaveMs = now
        end
        if not isServer() and (not stillQueued or (now - lastTransferSoundMs >= 120)) then
            self.character:getEmitter():playSound("PutItemInBag")
            lastTransferSoundMs = now
        end
        if not stillQueued or (now - lastTransferInvDirtyMs >= 180) then
            ISInventoryPage.renderDirty = true
            if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
                SN2CraftWindow.markInstanceDirty()
            end
            lastTransferInvDirtyMs = now
        end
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
        if not stillQueued or (now - lastTransferUiMs >= 180) then
            win:refreshData()
            lastTransferUiMs = now
        end
    end

    if not stillQueued then
        SN2TransferFlicker.releaseAll(self.terminalObj)
    end
    ISBaseTimedAction.perform(self)
    if perfT0 then
        SN2Perf.record("transferPerform", getTimestampMs() - perfT0)
    end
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
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        return (self.batchCount or 0) > 0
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
    local now = getTimestampMs()
    if now - lastTransferLoopSoundMs >= 200 then
        self.loopSound = self.character:getEmitter():playSound("RummageInInventory")
        lastTransferLoopSoundMs = now
    end
    SN2TransferFlicker.acquire(self.terminalObj, self.zoneName, self.wirelessItem ~= nil or type(self.terminalObj) == "string")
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
    self:stopLoopingSound()
    ISInventoryPage.renderDirty = true
    if StorageNetwork2 and StorageNetwork2.saveIfDirty then
        StorageNetwork2.saveIfDirty()
    end
    SN2TransferFlicker.releaseIfIdle(self.character, self.terminalObj, self)
end

function SN2WithdrawAction:stop()
    self:stopLoopingSound()
    ISInventoryPage.renderDirty = true
    if StorageNetwork2 and StorageNetwork2.saveIfDirty then
        StorageNetwork2.saveIfDirty()
    end
    local win = SN2TerminalWindow.instance
    if win and win:getIsVisible() and win.terminalObj == self.terminalObj then
        win:refreshData()
        lastTransferUiMs = getTimestampMs()
    end
    SN2TransferFlicker.releaseAll(self.terminalObj)
    ISBaseTimedAction.stop(self)
end

function SN2WithdrawAction:perform()
    local perfT0 = (SN2Perf and SN2Perf.enabled) and getTimestampMs() or nil
    self:stopLoopingSound()

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local character = self.character
        local terminalObj = self.terminalObj
        local bucketKey = self.bucketKey
        local args = SN2Net.buildTargetArgs(terminalObj, self.wirelessItem)
        args.zone = self.zoneName
        args.bucketKey = bucketKey
        args.count = self.batchCount
        local reqT0 = getTimestampMs()

        SN2Net.request("withdraw", args, function(res)
            local w = res and math.floor(res.withdrawn or 0) or 0
            local rem = res and math.floor(res.remaining or 0) or 0
            local ms = (res and res.elapsedMs) or (getTimestampMs() - reqT0)
            local blocked = res and res.blockedReason or nil
            local batteryEmpty = (blocked == "WIRELESS_BATTERY_EMPTY")

            if batteryEmpty or blocked == "NO_POWER" or blocked == "CONFLICT" or blocked == "SAFEHOUSE_DENIED" or blocked == "NOT_MEMBER" then
                cancelPendingSN2Actions(character, terminalObj, self)
            end

            local now = getTimestampMs()
            local stillQueued = hasQueuedSN2Transfer(character, terminalObj, self)

            if w > 0 then
                if not isServer() and (not stillQueued or (now - lastTransferSoundMs >= 120)) then
                    character:getEmitter():playSound("PutItemInBag")
                    lastTransferSoundMs = now
                end
                if not stillQueued or (now - lastTransferInvDirtyMs >= 180) then
                    ISInventoryPage.renderDirty = true
                    if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
                        SN2CraftWindow.markInstanceDirty()
                    end
                    lastTransferInvDirtyMs = now
                end
            end

            local win = SN2TerminalWindow.instance
            if win and win:getIsVisible() and win.terminalObj == terminalObj then
                if res and rem <= 0 then
                    win.selectedKeys[bucketKey] = nil
                end
                if batteryEmpty then
                    win.statusMessage = getText("UI_SN2_WirelessBatteryEmpty")
                elseif blocked == "CONFLICT" then
                    win.statusMessage = getText("UI_SN2_NetworkConflictBanner")
                elseif blocked == "SAFEHOUSE_DENIED" then
                    win.statusMessage = getText("UI_SN2_SafehouseDenied")
                elseif blocked == "NOT_MEMBER" then
                    win.statusMessage = getText("UI_SN2_NotMember")
                elseif w > 0 then
                    win.statusMessage = getText("UI_SN2_WithdrawDone", tostring(w), tostring(rem), string.format("%.2f", ms))
                end
                if not stillQueued or (now - lastTransferUiMs >= 180) then
                    win:refreshData()
                    lastTransferUiMs = now
                end
            end

            if not stillQueued then
                SN2TransferFlicker.releaseAll(terminalObj)
            end
        end)

        ISBaseTimedAction.perform(self)
        if perfT0 then
            SN2Perf.record("transferPerform", getTimestampMs() - perfT0)
        end
        return
    end

    local inv = self.character:getInventory()
    local res = StorageNetwork2.withdraw(self.terminalObj, self.zoneName, self.bucketKey, self.batchCount, inv)
    local w = res and math.floor(res.withdrawn or 0) or 0
    local rem = res and math.floor(res.remaining or 0) or 0
    local ms = res and (res.elapsedMs or 0) or 0

    local batteryEmpty = false
    local termBatteryEmpty = false
    if w > 0 and (res.withdrawnWeight or 0) > 0 then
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

    if batteryEmpty or termBatteryEmpty then
        cancelPendingSN2Actions(self.character, self.terminalObj, self)
    end

    local now = getTimestampMs()
    local stillQueued = hasQueuedSN2Transfer(self.character, self.terminalObj, self)

    if w > 0 then
        if not stillQueued or (now - lastTransferSaveMs >= 1000) then
            if StorageNetwork2.saveIfDirty then
                StorageNetwork2.saveIfDirty()
            end
            lastTransferSaveMs = now
        end
        if not isServer() and (not stillQueued or (now - lastTransferSoundMs >= 120)) then
            self.character:getEmitter():playSound("PutItemInBag")
            lastTransferSoundMs = now
        end
        if not stillQueued or (now - lastTransferInvDirtyMs >= 180) then
            ISInventoryPage.renderDirty = true
            if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
                SN2CraftWindow.markInstanceDirty()
            end
            lastTransferInvDirtyMs = now
        end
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
        if not stillQueued or (now - lastTransferUiMs >= 180) then
            win:refreshData()
            lastTransferUiMs = now
        end
    end

    if not stillQueued then
        SN2TransferFlicker.releaseAll(self.terminalObj)
    end
    ISBaseTimedAction.perform(self)
    if perfT0 then
        SN2Perf.record("transferPerform", getTimestampMs() - perfT0)
    end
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

    local isMP = SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()
    local isWireless = (wirelessItem ~= nil or type(terminalObj) == "string")
    local st = StorageNetwork2.inspectTerminalState(terminalObj)
    if not (isMP and isWireless) then
        if not st or not st.valid or not st.powered then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_CtxNoPowerTip") end
            return 0
        end
        if st.conflict then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_NetworkConflictBanner") end
            return 0
        end
        if isWireless and not st.hasWirelessStation then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessNoStation") end
            return 0
        end
    end

    local zone = zoneName or "NORMAL"
    local maxW = (zone == "FRIDGE") and ((st and st.fridgeMaxWeight) or 0) or ((st and st.normalMaxWeight) or 0)
    local curW = (zone == "FRIDGE") and ((st and st.fridgeCurrentWeight) or 0) or ((st and st.normalCurrentWeight) or 0)
    if isMP and win and win.terminalObj == terminalObj then
        if zone == "FRIDGE" then
            if (win.fridgeMaxWeight or 0) > 0 then
                maxW = win.fridgeMaxWeight
                curW = win.fridgeCurrentWeight or 0
            end
        else
            if (win.normalMaxWeight or 0) > 0 then
                maxW = win.normalMaxWeight
                curW = win.normalCurrentWeight or 0
            end
        end
    end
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
        if it and it ~= wirelessItem and not SN2_IsDepositBlockedByEquip(player, it) then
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

    if rejected > 0 then
        sayOverweightOverhead(player, string.format("%.2f / %.1f", curW, maxW))
    end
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

    local isMP = SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()
    local isWireless = (wirelessItem ~= nil or type(terminalObj) == "string")
    if not (isMP and isWireless) then
        local st = StorageNetwork2.inspectTerminalState(terminalObj)
        if not st or not st.valid or not st.powered then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_CtxNoPowerTip") end
            return 0
        end
        if st.conflict then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_NetworkConflictBanner") end
            return 0
        end
        if isWireless and not st.hasWirelessStation then
            if win and win:getIsVisible() then win.statusMessage = getText("UI_SN2_WirelessNoStation") end
            return 0
        end
    end

    local zone = zoneName or "NORMAL"
    local actionsQueued = 0

    local mpRowMap = nil
    if isMP and win and win.currentItems then
        mpRowMap = {}
        for i = 1, #win.currentItems do
            local r = win.currentItems[i]
            if r and r.key then
                mpRowMap[r.key] = r
            end
        end
    end

    for _, key in ipairs(bucketKeys) do
        local info = nil
        if isMP then
            local row = mpRowMap and mpRowMap[key] or nil
            if row and (tonumber(row.count) or 0) > 0 then
                info = {
                    exists = true,
                    count = tonumber(row.count) or 0,
                    unitWeight = tonumber(row.weight) or 0.5,
                }
            else
                local fallbackCount = (requestedQtyPerKey and requestedQtyPerKey > 0) and requestedQtyPerKey or 1
                info = {
                    exists = true,
                    count = fallbackCount,
                    unitWeight = 0.5,
                }
            end
        else
            info = StorageNetwork2.getWithdrawEntryInfo(terminalObj, zone, key)
        end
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
