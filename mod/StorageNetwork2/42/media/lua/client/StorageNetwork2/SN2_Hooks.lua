require "StorageNetwork2/SN2_TerminalUI"
require "StorageNetwork2/SN2_TransferAction"
require "StorageNetwork2/SN2_CraftUI"
require "Moveables/ISMoveableSpriteProps"

local OPEN_MAX_DIST = 3.5
local DIR_ORDER = { "s", "e", "n", "w" }
local trackedTerminals = {}

local DEVICE_META = {
    TERMINAL = {
        displayName = "SN2 Smart Storage Terminal",
        nameKey = "UI_SN2_DevName_TERMINAL",
        rotatable = true,
        solid = true,
    },
    CRATE = {
        displayName = "SN2 Smart Crate",
        nameKey = "UI_SN2_DevName_CRATE",
        rotatable = false,
        solid = true,
    },
    FRIDGE = {
        displayName = "SN2 Smart Fridge",
        nameKey = "UI_SN2_DevName_FRIDGE",
        rotatable = true,
        solid = true,
    },
    INCINERATOR = {
        displayName = "SN2 Smart Incinerator",
        nameKey = "UI_SN2_DevName_INCINERATOR",
        rotatable = true,
        solid = true,
    },
    WORKBENCH = {
        displayName = "SN2 Smart Workbench",
        nameKey = "UI_SN2_DevName_WORKBENCH",
        rotatable = true,
        solid = true,
        multiTile = true,
    },
    CABLE = {
        displayName = "SN2 Smart Cable",
        nameKey = "UI_SN2_DevName_CABLE",
        rotatable = false,
        solid = false,
    },
}

local function nextDirection(dir)
    for i = 1, #DIR_ORDER do
        if DIR_ORDER[i] == dir then
            return DIR_ORDER[(i % #DIR_ORDER) + 1]
        end
    end
    return "s"
end

local function parseSpriteMeta(spriteName)
    if not spriteName or spriteName == "" then return nil, nil, nil end
    local idxStr = string.match(spriteName, "^sn2_devices_01_(%d+)$")
    if idxStr then
        local id = tonumber(idxStr)
        if id >= 0 and id <= 3 then return "TERMINAL", DIR_ORDER[id + 1], 0 end
        if id == 4 then return "CRATE", "s", 0 end
        if id >= 8 and id <= 11 then return "FRIDGE", DIR_ORDER[(id - 8) + 1], 0 end
        if id >= 12 and id <= 15 then return "INCINERATOR", DIR_ORDER[(id - 12) + 1], 0 end
        if id >= 16 and id <= 31 then return "CABLE", "s", 0 end
    end
    local benchStr = string.match(spriteName, "^sn2_bench_01_(%d+)$")
    if benchStr then
        local id = tonumber(benchStr)
        if id >= 0 and id <= 31 then
            local base = id % 8
            local d = DIR_ORDER[math.floor(base / 2) + 1]
            local h = base % 2
            return "WORKBENCH", d, h
        end
    end
    if string.sub(spriteName, 1, 9) == "sn2_term_" then return "TERMINAL", nil, 0 end
    if string.sub(spriteName, 1, 10) == "sn2_crate_" then return "CRATE", "s", 0 end
    if string.sub(spriteName, 1, 11) == "sn2_fridge_" then return "FRIDGE", nil, 0 end
    if string.sub(spriteName, 1, 10) == "sn2_incin_" then return "INCINERATOR", nil, 0 end
    if string.sub(spriteName, 1, 10) == "sn2_cable_" then return "CABLE", "s", 0 end
    if string.sub(spriteName, 1, 10) == "sn2_bench_" then return "WORKBENCH", nil, 0 end
    return nil, nil, nil
end

local function getSN2DeviceType(obj)
    if not obj then return nil end
    local spr = obj.getSprite and obj:getSprite()
    local sprName = spr and spr.getName and spr:getName()
    local bySprite, _, _ = parseSpriteMeta(sprName)
    if bySprite and DEVICE_META[bySprite] then
        return bySprite
    end
    if not obj.getModData then return nil end
    local md = obj:getModData()
    if not md then return nil end
    if md.sn2Type and DEVICE_META[md.sn2Type] then
        return md.sn2Type
    end
    if md.sn2Terminal == true then
        return "TERMINAL"
    end
    return nil
end

local function initSN2ObjectMetadata(obj, deviceType, dir, half)
    if not obj or not deviceType then return end
    local md = obj:getModData()
    md.sn2Type = deviceType
    md.sn2Dir = dir or md.sn2Dir or "s"
    if deviceType == "WORKBENCH" then
        md.sn2Half = (half ~= nil) and half or (md.sn2Half or 0)
    end
    if instanceof(obj, "IsoThumpable") and DEVICE_META[deviceType].solid then
        obj:setIsThumpable(true)
        obj:setCanPassThrough(false)
        obj:setBlockAllTheSquare(true)
        if obj:getMaxHealth() <= 0 then
            obj:setMaxHealth(300)
            obj:setHealth(300)
        end
    end
    if deviceType == "TERMINAL" then
        md.sn2Terminal = true
        if not md.sn2NetworkId or md.sn2NetworkId == "" then
            if StorageNetwork2 then
                md.sn2NetworkId = StorageNetwork2.allocateNetworkId()
            end
        end
        trackedTerminals[obj] = true
    end
end

local function findWorkbenchOnSquare(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    if not objs then return nil end
    for i = objs:size() - 1, 0, -1 do
        local cand = objs:get(i)
        if getSN2DeviceType(cand) == "WORKBENCH" then
            return cand
        end
    end
    return nil
end

local function getWorkbenchPairDelta(dir, half)
    local sign = (half == 1) and -1 or 1
    if dir == "e" or dir == "w" then
        return 0, sign
    else
        return sign, 0
    end
end

local function findSolidDeviceOnSquare(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    if not objs then return nil end
    for i = objs:size() - 1, 0, -1 do
        local cand = objs:get(i)
        local t = getSN2DeviceType(cand)
        if t and DEVICE_META[t].solid then
            return cand
        end
    end
    return nil
end

local function countCratesAndCheckOthersOnSquare(sq)
    local crateCount = 0
    local hasOtherSolid = false
    if not sq then return 0, false end
    local objs = sq:getObjects()
    if not objs then return 0, false end
    for i = 0, objs:size() - 1 do
        local t = getSN2DeviceType(objs:get(i))
        if t == "CRATE" then
            crateCount = crateCount + 1
        elseif t and DEVICE_META[t].solid then
            hasOtherSolid = true
        end
    end
    return crateCount, hasOtherSolid
end

local function findCableOnSquare(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    if not objs then return nil end
    for i = 0, objs:size() - 1 do
        local cand = objs:get(i)
        if getSN2DeviceType(cand) == "CABLE" then
            return cand
        end
    end
    return nil
end

local function findSolidDeviceInObjects(worldobjects)
    if not worldobjects then return nil end
    local checkedSquares = {}
    local clickedSquares = {}
    for _, obj in ipairs(worldobjects) do
        local t = getSN2DeviceType(obj)
        if t and DEVICE_META[t].solid then
            return obj
        end
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not checkedSquares[sq] then
            checkedSquares[sq] = true
            table.insert(clickedSquares, sq)
            local hit = findSolidDeviceOnSquare(sq)
            if hit then return hit end
        end
    end
    local cell = getCell()
    if cell then
        for _, sq in ipairs(clickedSquares) do
            local fgSq = cell:getGridSquare(sq:getX() + 1, sq:getY() + 1, sq:getZ())
            local hit = findSolidDeviceOnSquare(fgSq)
            if hit then return hit end
        end
    end
    return nil
end

local function findCableInObjects(worldobjects)
    if not worldobjects then return nil end
    local checked = {}
    for _, obj in ipairs(worldobjects) do
        if getSN2DeviceType(obj) == "CABLE" then
            return obj
        end
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not checked[sq] then
            checked[sq] = true
            local hit = findCableOnSquare(sq)
            if hit then return hit end
        end
    end
    return nil
end

local function placeDeviceAtSquare(player, square, deviceType)
    if not square or not StorageNetwork2 then return end
    local meta = DEVICE_META[deviceType]
    if not meta then return end

    local crateYOffset = 0
    if meta.solid then
        if deviceType == "CRATE" then
            local crateCount, hasOther = countCratesAndCheckOthersOnSquare(square)
            if hasOther or crateCount >= 3 then
                if player then player:Say(getText("UI_SN2_PlaceOccupied")) end
                return
            end
            crateYOffset = crateCount * 32
        else
            if findSolidDeviceOnSquare(square) then
                if player then player:Say(getText("UI_SN2_PlaceOccupied")) end
                return
            end
        end
    else
        if findCableOnSquare(square) then
            if player then player:Say(getText("UI_SN2_CableOccupied")) end
            return
        end
    end

    StorageNetwork2.ensureSpritesRegistered()
    local cell = getCell()

    if deviceType == "WORKBENCH" then
        local sq2 = cell and cell:getGridSquare(square:getX() + 1, square:getY(), square:getZ())
        if not sq2 or not sq2:getFloor() or findSolidDeviceOnSquare(square) or findSolidDeviceOnSquare(sq2) then
            if player then player:Say(getText("UI_SN2_PlaceOccupied")) end
            return
        end
        local targets = {
            { sq = square, half = 0, spr = StorageNetwork2.getDeviceBaseSprite("WORKBENCH", "s", 0) },
            { sq = sq2,    half = 1, spr = StorageNetwork2.getDeviceBaseSprite("WORKBENCH", "s", 1) },
        }
        for _, part in ipairs(targets) do
            local partObj = IsoThumpable.new(cell, part.sq, part.spr, false, nil)
            partObj:setName(meta.displayName)
            partObj:setMaxHealth(400)
            partObj:setHealth(400)
            partObj:setThumpDmg(1)
            partObj:setIsThumpable(true)
            partObj:setHoppable(false)
            initSN2ObjectMetadata(partObj, "WORKBENCH", "s", part.half)
            part.sq:AddSpecialObject(partObj)
            part.sq:RecalcProperties()
            part.sq:RecalcAllWithNeighbours(true)
            if isClient() and partObj.transmitCompleteItemToServer then
                partObj:transmitCompleteItemToServer()
            end
        end
        StorageNetwork2.refreshNetworkAtSquare(square)
        return
    end

    local spriteName = StorageNetwork2.getDeviceBaseSprite(deviceType, "s", 0)
    local obj

    if meta.solid then
        obj = IsoThumpable.new(cell, square, spriteName, false, nil)
        obj:setName(meta.displayName)
        obj:setMaxHealth(300)
        obj:setHealth(300)
        obj:setThumpDmg(1)
        obj:setIsThumpable(true)
        obj:setHoppable(false)
        initSN2ObjectMetadata(obj, deviceType, "s")
        if crateYOffset > 0 and obj.setRenderYOffset then
            obj:setRenderYOffset(crateYOffset)
        end
        square:AddSpecialObject(obj)
    else
        obj = IsoObject.new(cell, square, spriteName)
        obj:setName(meta.displayName)
        initSN2ObjectMetadata(obj, "CABLE", "s")
        square:AddTileObject(obj)
    end

    square:RecalcProperties()
    square:RecalcAllWithNeighbours(true)
    StorageNetwork2.refreshNetworkAtSquare(square)

    if isClient() and obj.transmitCompleteItemToServer then
        obj:transmitCompleteItemToServer()
    end
end

local function rotateDeviceObject(devObj)
    if not devObj or not StorageNetwork2 then return end
    local t = getSN2DeviceType(devObj)
    if not t or not DEVICE_META[t].rotatable then return end
    local md = devObj:getModData()
    local curDir = md.sn2Dir or "s"
    local newDir = nextDirection(curDir)

    if t == "WORKBENCH" then
        if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopAll then
            SN2WorkbenchJobManager.stopAll()
        end
        local sq = devObj:getSquare()
        local cell = getCell()
        if not sq or not cell then return end
        local spr = devObj:getSprite()
        local _, sprDir, sprHalf = parseSpriteMeta(spr and spr:getName())
        local half = sprHalf or (md.sn2Half or 0)
        local d = sprDir or curDir
        local dx, dy = getWorkbenchPairDelta(d, half)
        local otherSq = cell:getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ())
        local otherObj = otherSq and findWorkbenchOnSquare(otherSq) or nil
        local anchorSq = (half == 0) and sq or otherSq
        local anchorObj = (half == 0) and devObj or otherObj
        local secondObj = (half == 0) and otherObj or devObj
        local secondOldSq = (half == 0) and otherSq or sq
        if not anchorSq or not anchorObj or not secondObj then return end

        local ndx, ndy = getWorkbenchPairDelta(newDir, 0)
        local secondNewSq = cell:getGridSquare(anchorSq:getX() + ndx, anchorSq:getY() + ndy, anchorSq:getZ())
        if not secondNewSq or not secondNewSq:getFloor() then return end
        if secondNewSq ~= secondOldSq and findSolidDeviceOnSquare(secondNewSq) then
            return
        end

        if secondOldSq and secondNewSq ~= secondOldSq then
            StorageNetwork2.removeWorkbenchLightAtSquare(secondOldSq)
            if isClient() and secondOldSq.transmitRemoveItemFromSquare then
                secondOldSq:transmitRemoveItemFromSquare(secondObj)
            end
            secondOldSq:RemoveTileObject(secondObj)
            secondOldSq:RecalcProperties()
            secondOldSq:RecalcAllWithNeighbours(true)

            secondNewSq:AddSpecialObject(secondObj)
            secondNewSq:RecalcProperties()
            secondNewSq:RecalcAllWithNeighbours(true)
            if isClient() and secondObj.transmitCompleteItemToServer then
                secondObj:transmitCompleteItemToServer()
            end
        end

        initSN2ObjectMetadata(anchorObj, "WORKBENCH", newDir, 0)
        initSN2ObjectMetadata(secondObj, "WORKBENCH", newDir, 1)
        StorageNetwork2.refreshNetworkAtSquare(anchorSq)
        if secondOldSq and secondOldSq ~= secondNewSq then
            StorageNetwork2.refreshNetworkAtSquare(secondOldSq)
        end
        return
    end

    md.sn2Dir = newDir
    StorageNetwork2.refreshNetworkForObject(devObj)
end

local function removeDeviceObject(player, devObj)
    if not devObj then return end
    local t = getSN2DeviceType(devObj)
    local md = devObj:getModData()

    if t == "WORKBENCH" then
        if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopAll then
            SN2WorkbenchJobManager.stopAll()
        end
        local sq = devObj:getSquare()
        local cell = getCell()
        local spr = devObj:getSprite()
        local _, sprDir, sprHalf = parseSpriteMeta(spr and spr:getName())
        local half = sprHalf or (md and md.sn2Half) or 0
        local dir = sprDir or (md and md.sn2Dir) or "s"
        local dx, dy = getWorkbenchPairDelta(dir, half)
        local pairSq = (sq and cell) and cell:getGridSquare(sq:getX() + dx, sq:getY() + dy, sq:getZ()) or nil
        local pairObj = pairSq and findWorkbenchOnSquare(pairSq) or nil

        local function removeSingle(targetSq, targetObj)
            if not targetSq or not targetObj then return end
            if StorageNetwork2 then
                StorageNetwork2.removeWorkbenchLightAtSquare(targetSq)
            end
            if isClient() and targetSq.transmitRemoveItemFromSquare then
                targetSq:transmitRemoveItemFromSquare(targetObj)
            end
            targetSq:RemoveTileObject(targetObj)
            targetSq:RecalcProperties()
            targetSq:RecalcAllWithNeighbours(true)
        end

        removeSingle(sq, devObj)
        removeSingle(pairSq, pairObj)
        if sq and StorageNetwork2 then
            StorageNetwork2.refreshNetworkAtSquare(sq)
        end
        if pairSq and StorageNetwork2 then
            StorageNetwork2.refreshNetworkAtSquare(pairSq)
        end
        return
    end

    if t == "TERMINAL" and StorageNetwork2 then
        if not StorageNetwork2.isTerminalEmpty(devObj) then
            if player then
                player:Say(getText("UI_SN2_CannotRemoveNonEmpty"))
            end
            return
        end
        trackedTerminals[devObj] = nil
        if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
            SN2WorkbenchJobManager.stopJob(devObj, nil)
        end
        if SN2TransferFlicker and SN2TransferFlicker.stopEasterEgg then
            SN2TransferFlicker.stopEasterEgg(devObj)
        end
        if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == devObj then
            SN2TerminalWindow.instance:close()
        end
        if md and md.sn2NetworkId then
            StorageNetwork2.onTerminalRemoved(md.sn2NetworkId)
        end
    end

    local sq = devObj:getSquare()
    if sq then
        if isClient() and sq.transmitRemoveItemFromSquare then
            sq:transmitRemoveItemFromSquare(devObj)
        end
        sq:RemoveTileObject(devObj)
        sq:RecalcProperties()
        sq:RecalcAllWithNeighbours(true)
        if StorageNetwork2 then
            StorageNetwork2.refreshNetworkAtSquare(sq)
        end
    end
end

local function spawnTestItemsToPlayer(player)
    if not player then return end
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
    end
    local inv = player:getInventory()
    if not inv then return end
    inv:AddItem("StorageNetwork2.SmartTerminal")
    inv:AddItem("StorageNetwork2.SmartCrate")
    inv:AddItem("StorageNetwork2.SmartCrate")
    inv:AddItem("StorageNetwork2.SmartFridge")
    inv:AddItem("StorageNetwork2.SmartIncinerator")
    inv:AddItem("StorageNetwork2.SmartWorkbench")
    for _ = 1, 10 do
        inv:AddItem("StorageNetwork2.SmartCable")
    end
    player:Say(getText("UI_SN2_SpawnItemsDone"))
end

-- ============================================================================
-- Native B42 Moveables Integration (Pickup / Place / Rotate / Scrap)
-- ============================================================================
if ISMoveableSpriteProps and not SN2_MoveablesHooked then
    SN2_MoveablesHooked = true

    local origCanPickUp = ISMoveableSpriteProps.canPickUpMoveable
    function ISMoveableSpriteProps:canPickUpMoveable(_character, _square, _object)
        if _object and getSN2DeviceType(_object) == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                return false
            end
        end
        return origCanPickUp(self, _character, _square, _object)
    end

    local origCanPickUpInternal = ISMoveableSpriteProps.canPickUpMoveableInternal
    function ISMoveableSpriteProps:canPickUpMoveableInternal(_character, _square, _object, _isMulti)
        if _object and getSN2DeviceType(_object) == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                return false
            end
        end
        return origCanPickUpInternal(self, _character, _square, _object, _isMulti)
    end

    local origGetInfoPanelFlagsGeneral = ISMoveableSpriteProps.getInfoPanelFlagsGeneral
    function ISMoveableSpriteProps:getInfoPanelFlagsGeneral(_square, _object, _player, _mode)
        origGetInfoPanelFlagsGeneral(self, _square, _object, _player, _mode)
        if (_mode == "pickup" or _mode == "scrap") and _object and getSN2DeviceType(_object) == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                InfoPanelFlags.hasItems = true
            end
        end
    end

    local origInstanceItem = ISMoveableSpriteProps.instanceItem
    function ISMoveableSpriteProps:instanceItem(_spriteNameOverride)
        local targetSprite = _spriteNameOverride or self.spriteName
        local devType, _ = parseSpriteMeta(targetSprite)
        if devType == "CABLE" then
            return origInstanceItem(self, "sn2_devices_01_16")
        end
        return origInstanceItem(self, _spriteNameOverride)
    end

    local origCanPlaceInternal = ISMoveableSpriteProps.canPlaceMoveableInternal
    function ISMoveableSpriteProps:canPlaceMoveableInternal(_character, _square, _item, _forceTypeObject)
        if _square and self.type == "Object" then
            local crateCount, hasOtherSolid = countCratesAndCheckOthersOnSquare(_square)
            local placingType, _ = parseSpriteMeta(self.spriteName)
            if hasOtherSolid then
                return false
            end
            if placingType == "TERMINAL" or placingType == "FRIDGE" or placingType == "INCINERATOR" or placingType == "WORKBENCH" then
                if crateCount > 0 then
                    return false
                end
            elseif placingType == "CRATE" then
                if crateCount >= 3 then
                    return false
                end
            end
        end
        local ok = origCanPlaceInternal(self, _character, _square, _item, _forceTypeObject)
        if ok and _square then
            local placingType, _ = parseSpriteMeta(self.spriteName)
            if placingType == "CRATE" then
                local crateCount, _ = countCratesAndCheckOthersOnSquare(_square)
                if crateCount > 0 then
                    self.yOffsetCursor = crateCount * 32
                end
            end
        end
        return ok
    end

    local origPickUpInternal = ISMoveableSpriteProps.pickUpMoveableInternal
    function ISMoveableSpriteProps:pickUpMoveableInternal(_character, _square, _object, _sprInstance, _spriteName, _createItem, _rotating)
        local devType = _object and getSN2DeviceType(_object) or nil
        if devType == "TERMINAL" and not _rotating and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                if _character then
                    _character:Say(getText("UI_SN2_CannotRemoveNonEmpty"))
                end
                return nil
            end
            trackedTerminals[_object] = nil
            if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
                SN2WorkbenchJobManager.stopJob(_object, nil)
            end
            if SN2TransferFlicker and SN2TransferFlicker.stopEasterEgg then
                SN2TransferFlicker.stopEasterEgg(_object)
            end
            if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == _object then
                SN2TerminalWindow.instance:close()
            end
            local md = _object:getModData()
            if md and md.sn2NetworkId then
                StorageNetwork2.onTerminalRemoved(md.sn2NetworkId)
            end
        elseif devType == "WORKBENCH" and SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopAll then
            SN2WorkbenchJobManager.stopAll()
        end

        local item = origPickUpInternal(self, _character, _square, _object, _sprInstance, _spriteName, _createItem, _rotating)
        if devType and _square and StorageNetwork2 then
            if devType == "WORKBENCH" then
                StorageNetwork2.removeWorkbenchLightAtSquare(_square)
            end
            StorageNetwork2.refreshNetworkAtSquare(_square)
        end
        return item
    end

    local origPlaceInternal = ISMoveableSpriteProps.placeMoveableInternal
    function ISMoveableSpriteProps:placeMoveableInternal(_character, _square, _item, _spriteName)
        origPlaceInternal(self, _character, _square, _item, _spriteName)
        local devType, devDir, devHalf = parseSpriteMeta(_spriteName)
        if devType and _square then
            local objs = _square:getObjects()
            if objs then
                for i = objs:size() - 1, 0, -1 do
                    local cand = objs:get(i)
                    local cType = getSN2DeviceType(cand)
                    if cType == devType then
                        initSN2ObjectMetadata(cand, devType, devDir or "s", devHalf)
                        break
                    end
                end
            end
            if StorageNetwork2 then
                StorageNetwork2.refreshNetworkAtSquare(_square)
            end
        end
    end

    local origRotateInternal = ISMoveableSpriteProps.rotateMoveableInternal
    function ISMoveableSpriteProps:rotateMoveableInternal(_character, _square, _origSpriteName)
        origRotateInternal(self, _character, _square, _origSpriteName)
        if _square and StorageNetwork2 then
            local objs = _square:getObjects()
            if objs then
                for i = 0, objs:size() - 1 do
                    local cand = objs:get(i)
                    local spr = cand:getSprite()
                    local sprName = spr and spr:getName()
                    local devType, devDir, devHalf = parseSpriteMeta(sprName)
                    if devType and devDir then
                        initSN2ObjectMetadata(cand, devType, devDir, devHalf)
                    end
                end
            end
            StorageNetwork2.refreshNetworkAtSquare(_square)
        end
    end

    local origCanScrapObject = ISMoveableSpriteProps.canScrapObject
    function ISMoveableSpriteProps:canScrapObject(_character)
        if self.object and getSN2DeviceType(self.object) == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(self.object) then
                return { canScrap = false, containerFull = true }, 0, nil
            end
        end
        return origCanScrapObject(self, _character)
    end

    local origCanScrapObjectInternal = ISMoveableSpriteProps.canScrapObjectInternal
    function ISMoveableSpriteProps:canScrapObjectInternal(_result, _object)
        if _object and getSN2DeviceType(_object) == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                if _result then
                    _result.containerFull = true
                end
                return false
            end
        end
        return origCanScrapObjectInternal(self, _result, _object)
    end

    local origScrapObjectInternal = ISMoveableSpriteProps.scrapObjectInternal
    function ISMoveableSpriteProps:scrapObjectInternal(_character, _scrapDef, _square, _object, _scrapResult, _chance, _perkName)
        local devType = _object and getSN2DeviceType(_object) or nil
        if devType == "TERMINAL" and StorageNetwork2 then
            if not StorageNetwork2.isTerminalEmpty(_object) then
                if _character then
                    _character:Say(getText("UI_SN2_CannotRemoveNonEmpty"))
                end
                return 0
            end
            trackedTerminals[_object] = nil
            if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
                SN2WorkbenchJobManager.stopJob(_object, nil)
            end
            if SN2TransferFlicker and SN2TransferFlicker.stopEasterEgg then
                SN2TransferFlicker.stopEasterEgg(_object)
            end
            if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == _object then
                SN2TerminalWindow.instance:close()
            end
            local md = _object:getModData()
            if md and md.sn2NetworkId then
                StorageNetwork2.onTerminalRemoved(md.sn2NetworkId)
            end
        elseif devType == "WORKBENCH" and SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopAll then
            SN2WorkbenchJobManager.stopAll()
        end

        local added = origScrapObjectInternal(self, _character, _scrapDef, _square, _object, _scrapResult, _chance, _perkName)
        if devType and _square and StorageNetwork2 then
            if devType == "WORKBENCH" then
                StorageNetwork2.removeWorkbenchLightAtSquare(_square)
            end
            StorageNetwork2.refreshNetworkAtSquare(_square)
        end
        return added
    end
end

-- ============================================================================
-- Native B42 Build Menu Callbacks (ISBuildIsoEntity OnIsValid / OnCreate)
-- ============================================================================
SN2BuildCallbacks = SN2BuildCallbacks or {}

function SN2BuildCallbacks.solidOnIsValid(params)
    if not params or not params.square or not params.square:getFloor() then
        return false
    end
    if findSolidDeviceOnSquare(params.square) ~= nil then
        return false
    end
    return true
end

function SN2BuildCallbacks.crateOnIsValid(params)
    if not params or not params.square or not params.square:getFloor() then
        return false
    end
    local crateCount, hasOtherSolid = countCratesAndCheckOthersOnSquare(params.square)
    return (not hasOtherSolid) and (crateCount < 3)
end

function SN2BuildCallbacks.cableOnIsValid(params)
    if not params or not params.square or not params.square:getFloor() then
        return false
    end
    return findCableOnSquare(params.square) == nil
end

function SN2BuildCallbacks.onCreate(params)
    local obj = params and params.thumpable
    if not obj then return nil end

    local spr = obj.getSprite and obj:getSprite()
    local sprName = spr and spr.getName and spr:getName()
    local devType, devDir, devHalf = parseSpriteMeta(sprName)
    if not devDir and params.facing then
        local f = string.lower(tostring(params.facing))
        if f == "s" or f == "e" or f == "n" or f == "w" then
            devDir = f
        else
            devDir = "s"
        end
    end

    if devType and DEVICE_META[devType] then
        obj:setName(DEVICE_META[devType].displayName)
        initSN2ObjectMetadata(obj, devType, devDir or "s", devHalf)
        local sq = obj:getSquare()
        if sq and StorageNetwork2 then
            StorageNetwork2.refreshNetworkAtSquare(sq)
        end
    end
    return nil
end

-- ============================================================================
-- Lifecycle & Context Menu Hooks
-- ============================================================================
local function ensureSpritesEarly()
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
    end
end

local function onSN2LoadGridsquare(square)
    if not square or not StorageNetwork2 then return end
    StorageNetwork2.ensureSpritesRegistered()
    local objs = square:getObjects()
    if not objs then return end
    local foundAny = false
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local t = getSN2DeviceType(obj)
        if t then
            foundAny = true
            local spr = obj:getSprite()
            local _, d, h = parseSpriteMeta(spr and spr:getName())
            initSN2ObjectMetadata(obj, t, d, h)
            if t == "TERMINAL" then
                StorageNetwork2.migrateLegacyTerminalIfNeeded(obj)
                trackedTerminals[obj] = true
            end
        end
    end
    if foundAny then
        StorageNetwork2.refreshNetworkAtSquare(square)
    end
end

local function onSN2EveryOneMinute()
    if not StorageNetwork2 then return end
    local stale = {}
    for termObj, _ in pairs(trackedTerminals) do
        local sq = termObj and termObj.getSquare and termObj:getSquare()
        if not sq then
            table.insert(stale, termObj)
        elseif not SN2TransferFlicker.isActive(termObj)
                and not (SN2CraftWindow and SN2CraftWindow.isWorkbenchAnimating and SN2CraftWindow.isWorkbenchAnimating(termObj)) then
            StorageNetwork2.refreshNetworkAtSquare(sq)
        end
    end
    for _, obj in ipairs(stale) do
        trackedTerminals[obj] = nil
    end
end

local function onSN2GameStart()
    trackedTerminals = {}
    if SN2WorkbenchJobManager and SN2WorkbenchJobManager.resetAll then
        SN2WorkbenchJobManager.resetAll()
    end
    if SN2TransferFlicker and SN2TransferFlicker.resetAll then
        SN2TransferFlicker.resetAll()
    end
    if StorageNetwork2 then
        StorageNetwork2.onGameStart()
    else
        print("[StorageNetwork2] WARNING: Java API 'StorageNetwork2' is not available. Is ZombieBuddy active?")
    end
end

local function onSN2Save()
    if StorageNetwork2 then
        StorageNetwork2.saveIfDirty()
    end
end

local function onSN2FillWorldContextMenu(playerNum, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local solidObj = findSolidDeviceInObjects(worldobjects)
    local cableObj = findCableInObjects(worldobjects)
    local solidType = solidObj and getSN2DeviceType(solidObj) or nil

    -- 1) Top-level Terminal Interaction (Open / Power / Conflict)
    if solidObj and solidType == "TERMINAL" and StorageNetwork2 then
        local st = StorageNetwork2.inspectTerminalState(solidObj)
        if not SN2TransferFlicker.isActive(solidObj)
                and not (SN2CraftWindow and SN2CraftWindow.isWorkbenchAnimating and SN2CraftWindow.isWorkbenchAnimating(solidObj)) then
            StorageNetwork2.refreshNetworkForObject(solidObj)
        end

        if st and st.conflict then
            local opt = context:addOption(getText("UI_SN2_CtxOpenTerminalConflict"), nil, nil)
            opt.notAvailable = true
            local tip = ISWorldObjectContextMenu.addToolTip()
            tip.description = getText("UI_SN2_CtxConflictTip", tostring(math.floor(st.terminalCount or 2)))
            opt.toolTip = tip
        elseif st and st.powered then
            context:addOption(getText("UI_SN2_CtxOpenTerminal"), solidObj, function(targetObj)
                local tSq = targetObj:getSquare()
                if not tSq then return end
                local openDist = SN2_GetInteractRange and SN2_GetInteractRange() or OPEN_MAX_DIST
                local dx = player:getX() - (tSq:getX() + 0.5)
                local dy = player:getY() - (tSq:getY() + 0.5)
                local dz = math.abs(player:getZ() - tSq:getZ())
                if dz > 0 or (dx * dx + dy * dy) > (openDist * openDist) then
                    player:Say(getText("UI_SN2_CtxTooFar"))
                    return
                end
                SN2TerminalWindow.openForObject(playerNum, targetObj)
            end)
        else
            local opt = context:addOption(getText("UI_SN2_CtxOpenTerminalNoPower"), nil, nil)
            opt.notAvailable = true
            local tip = ISWorldObjectContextMenu.addToolTip()
            tip.description = getText("UI_SN2_CtxNoPowerTip")
            opt.toolTip = tip
        end
    end

    -- 2) Collapsible Debug Submenu (only visible when launched with -debug)
    local isDebug = (isDebugEnabled and isDebugEnabled()) or (getCore and getCore():getDebug())
    local firstObj = worldobjects and worldobjects[1]
    local targetSq = firstObj and firstObj.getSquare and firstObj:getSquare()
    if isDebug and (targetSq or solidObj or cableObj) then
        local debugOpt = context:addOption(getText("UI_SN2_CtxDebugMenu"), nil, nil)
        local subMenu = ISContextMenu:getNew(context)
        context:addSubMenu(debugOpt, subMenu)

        subMenu:addOption(getText("UI_SN2_CtxSpawnItems"), player, function(p)
            spawnTestItemsToPlayer(p)
        end)

        if solidObj and solidType == "TERMINAL" and SN2TransferFlicker then
            local eggOn = SN2TransferFlicker.isEasterEggActive(solidObj)
            local eggLabel = eggOn and getText("UI_SN2_CtxStopRandomFlicker") or getText("UI_SN2_CtxStartRandomFlicker")
            subMenu:addOption(eggLabel, solidObj, function(obj)
                SN2TransferFlicker.toggleEasterEgg(obj)
            end)
        end

        if targetSq then
            subMenu:addOption(getText("UI_SN2_CtxPlaceTerminal"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "TERMINAL") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceCrate"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "CRATE") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceFridge"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "FRIDGE") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceIncinerator"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "INCINERATOR") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceWorkbench"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "WORKBENCH") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceCable"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "CABLE") end)
        end

        if solidObj and solidType and DEVICE_META[solidType].rotatable then
            subMenu:addOption(getText("UI_SN2_CtxRotateDevice"), solidObj, function(obj)
                rotateDeviceObject(obj)
            end)
        end

        if solidObj and solidType then
            local devLabel = getText(DEVICE_META[solidType].nameKey)
            if solidType == "TERMINAL" and StorageNetwork2 and not StorageNetwork2.isTerminalEmpty(solidObj) then
                local remOpt = subMenu:addOption(getText("UI_SN2_CtxRemoveDevice", devLabel), nil, nil)
                remOpt.notAvailable = true
                local tip = ISWorldObjectContextMenu.addToolTip()
                tip.description = getText("UI_SN2_CannotRemoveNonEmpty")
                remOpt.toolTip = tip
            else
                subMenu:addOption(getText("UI_SN2_CtxRemoveDevice", devLabel), solidObj, function(obj)
                    removeDeviceObject(player, obj)
                end)
            end
        end

        if cableObj then
            subMenu:addOption(getText("UI_SN2_CtxRemoveCable"), cableObj, function(obj)
                removeDeviceObject(player, obj)
            end)
        end
    end
end

local function onSN2FillInventoryContextMenu(playerNum, context, items)
    if not StorageNetwork2 then return end
    local termWin = SN2TerminalWindow.instance
    if not (termWin and termWin:getIsVisible() and termWin.terminalObj) then
        return
    end

    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local unwrapped = ISInventoryPane.getActualItems(items)
    if not unwrapped or #unwrapped == 0 then return end

    local eligibleDeposit = {}
    for _, item in ipairs(unwrapped) do
        if item and not player:isEquipped(item) and not player:isAttachedItem(item) then
            table.insert(eligibleDeposit, item)
        end
    end

    if #eligibleDeposit > 0 then
        local activeZone = termWin:getActiveZone()
        local label
        if activeZone == "FRIDGE" then
            label = (#eligibleDeposit == 1)
                and getText("UI_SN2_CtxDepositFridgeOne", tostring(eligibleDeposit[1]:getDisplayName()))
                or getText("UI_SN2_CtxDepositFridgeMany", tostring(#eligibleDeposit))
        else
            label = (#eligibleDeposit == 1)
                and getText("UI_SN2_CtxDepositOne", tostring(eligibleDeposit[1]:getDisplayName()))
                or getText("UI_SN2_CtxDepositMany", tostring(#eligibleDeposit))
        end

        context:addOption(label, eligibleDeposit, function(list)
            local win = SN2TerminalWindow.instance
            if not (win and win:getIsVisible() and win.terminalObj) then return end
            SN2_QueueDeposit(player, win.terminalObj, list, win:getActiveZone())
        end)
    end
end

if Events.OnGameBoot then
    Events.OnGameBoot.Add(ensureSpritesEarly)
end
if Events.OnLoadedTileDefinitions then
    Events.OnLoadedTileDefinitions.Add(ensureSpritesEarly)
end
Events.OnGameStart.Add(onSN2GameStart)
Events.OnSave.Add(onSN2Save)
Events.LoadGridsquare.Add(onSN2LoadGridsquare)
Events.EveryOneMinute.Add(onSN2EveryOneMinute)
Events.OnFillWorldObjectContextMenu.Add(onSN2FillWorldContextMenu)
Events.OnFillInventoryObjectContextMenu.Add(onSN2FillInventoryContextMenu)
