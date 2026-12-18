require "StorageNetwork2/SN2_NetClient"
require "StorageNetwork2/SN2_TerminalUI"
require "StorageNetwork2/SN2_TransferAction"
require "StorageNetwork2/SN2_CraftUI"
require "Moveables/ISMoveableSpriteProps"

local function notifyRefreshAtSquare(sq)
    if not sq then return end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.notify("refreshNet", { x = sq:getX(), y = sq:getY(), z = sq:getZ() })
    elseif StorageNetwork2 and StorageNetwork2.refreshNetworkAtSquare then
        StorageNetwork2.refreshNetworkAtSquare(sq)
    end
end

local function notifyTerminalClaimed(obj, player)
    if not obj or not obj.getSquare then return end
    local sq = obj:getSquare()
    if not sq then return end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.notify("claimTerminal", { x = sq:getX(), y = sq:getY(), z = sq:getZ(), tx = sq:getX(), ty = sq:getY(), tz = sq:getZ() })
    elseif StorageNetwork2 and StorageNetwork2.registerTerminalCreator and player then
        StorageNetwork2.registerTerminalCreator(obj, player)
    end
end

local function syncTraitsForPlayer(player)
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.notify("syncMyTraits", {})
    elseif StorageNetwork2 and StorageNetwork2.syncPlayerTraits and player then
        StorageNetwork2.syncPlayerTraits(player)
    end
end
require "ISUI/ISInventoryPane"
require "Hotbar/ISHotbar"

local OPEN_MAX_DIST = 3.5
local DIR_ORDER = { "s", "e", "n", "w" }
local trackedTerminals = {}
function SN2_TrackTerminal(obj)
    if obj then trackedTerminals[obj] = true end
end
local sn2DiscoRunning = false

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
    WIRELESS_STATION = {
        displayName = "SN2 Smart Wireless Station",
        nameKey = "UI_SN2_DevName_WIRELESS_STATION",
        rotatable = false,
        solid = true,
    },
    CABLE = {
        displayName = "SN2 Smart Cable",
        nameKey = "UI_SN2_DevName_CABLE",
        rotatable = false,
        solid = false,
    },
}

local function parseSpriteMeta(spriteName)
    if not spriteName or spriteName == "" then return nil, nil, nil end
    local idxStr = string.match(spriteName, "^sn2_devices_01_(%d+)$")
    if idxStr then
        local id = tonumber(idxStr)
        if id >= 0 and id <= 3 then return "TERMINAL", DIR_ORDER[id + 1], 0 end
        if id == 4 then return "CRATE", "s", 0 end
        if id == 5 then return "WIRELESS_STATION", "s", 0 end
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
    if string.sub(spriteName, 1, 13) == "sn2_wireless_" then return "WIRELESS_STATION", "s", 0 end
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

local function findTerminalOnSquare(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    if not objs then return nil end
    for i = objs:size() - 1, 0, -1 do
        local cand = objs:get(i)
        if getSN2DeviceType(cand) == "TERMINAL" then
            return cand
        end
    end
    return nil
end

local function isScreenPointOverTerminal(playerNum, termObj, mx, my)
    if not termObj or mx == nil or my == nil then return false end
    local sq = termObj:getSquare()
    if not sq or not isoToScreenX or not isoToScreenY then return false end
    local pNum = playerNum or 0
    local zoom = (getCore and getCore().getZoom and getCore():getZoom(pNum)) or 1.0
    local cx = isoToScreenX(pNum, sq:getX() + 0.5, sq:getY() + 0.5, sq:getZ())
    local cy = isoToScreenY(pNum, sq:getX() + 0.5, sq:getY() + 0.5, sq:getZ())
    local rx = (mx - cx) * zoom
    local ry = (my - cy) * zoom
    return rx >= -47 and rx <= 48 and ry >= -112 and ry <= 30
end

local TERMINAL_PICK_OFFSETS = {
    { 1, 1 },
    { 1, 0 },
    { 0, 1 },
    { 0, 0 },
}

local function findTerminalAtScreenClick(playerNum, worldobjects, mx, my)
    if not worldobjects then return nil end
    local checkedSquares = {}
    local clickedSquares = {}
    for _, obj in ipairs(worldobjects) do
        if getSN2DeviceType(obj) == "TERMINAL" then
            if mx == nil or my == nil or isScreenPointOverTerminal(playerNum, obj, mx, my) then
                return obj
            end
        end
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not checkedSquares[sq] then
            checkedSquares[sq] = true
            table.insert(clickedSquares, sq)
        end
    end

    local cell = getCell()
    if cell and mx ~= nil and my ~= nil then
        for _, off in ipairs(TERMINAL_PICK_OFFSETS) do
            for _, sq in ipairs(clickedSquares) do
                local candSq = cell:getGridSquare(sq:getX() + off[1], sq:getY() + off[2], sq:getZ())
                local cand = findTerminalOnSquare(candSq)
                if cand and isScreenPointOverTerminal(playerNum, cand, mx, my) then
                    return cand
                end
            end
        end
    end

    for _, sq in ipairs(clickedSquares) do
        local hit = findTerminalOnSquare(sq)
        if hit then return hit end
    end
    if cell then
        for _, sq in ipairs(clickedSquares) do
            local fgSq = cell:getGridSquare(sq:getX() + 1, sq:getY() + 1, sq:getZ())
            local hit = findTerminalOnSquare(fgSq)
            if hit then return hit end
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

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.notify("debugPlace", {
            x = square:getX(),
            y = square:getY(),
            z = square:getZ(),
            deviceType = deviceType,
        })
        return
    end

    local crateYOffset = 0
    if meta.solid then
        if deviceType == "CRATE" then
            local crateCount, hasOther = countCratesAndCheckOthersOnSquare(square)
            if hasOther or crateCount >= 3 then
                if player then player:Say(getText("UI_SN2_PlaceOccupied")) end
                return
            end
            if crateCount > 0 then
                local crateSpr = getSprite(StorageNetwork2.getDeviceBaseSprite("CRATE", "s", 0))
                if ISMoveableSpriteProps and crateSpr then
                    crateYOffset = ISMoveableSpriteProps.new(crateSpr):getTotalTableHeight(square) or 0
                end
                if crateYOffset <= 0 then
                    crateYOffset = crateCount * 27
                end
            end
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
        notifyRefreshAtSquare(square)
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
    if isClient() and obj.transmitCompleteItemToServer then
        obj:transmitCompleteItemToServer()
    end
    if deviceType == "TERMINAL" then
        notifyTerminalClaimed(obj, player)
    end
    notifyRefreshAtSquare(square)
end

local function removeDeviceObject(player, devObj)
    if not devObj then return end
    local t = getSN2DeviceType(devObj)
    local md = devObj:getModData()

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local sq = devObj:getSquare()
        if sq then
            if t == "TERMINAL" and SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == devObj then
                SN2TerminalWindow.instance:close()
            end
            SN2Net.notify("debugRemove", {
                x = sq:getX(),
                y = sq:getY(),
                z = sq:getZ(),
                deviceType = t,
            })
        end
        return
    end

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
            notifyRefreshAtSquare(sq)
        end
        if pairSq and StorageNetwork2 then
            notifyRefreshAtSquare(pairSq)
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
        if StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(devObj) then
            StorageNetwork2.toggleDiscoMode(devObj)
            sn2DiscoRunning = StorageNetwork2.hasAnyDiscoActive and StorageNetwork2.hasAnyDiscoActive() or false
        end
        if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
            SN2WorkbenchJobManager.stopJob(devObj, nil)
        end
        if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == devObj then
            SN2TerminalWindow.instance:close()
        end
        if md and md.sn2NetworkId then
            if player and player.getInventory then
                StorageNetwork2.removeTerminalBattery(devObj, player:getInventory())
            end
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
            notifyRefreshAtSquare(sq)
        end
    end
end

local function spawnTestItemsToPlayer(player)
    if not player then return end
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
    end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.notify("debugSpawnItems", {})
        player:Say(getText("UI_SN2_SpawnItemsDone"))
        return
    end
    local inv = player:getInventory()
    if not inv then return end
    inv:AddItem("StorageNetwork2.SmartTerminal")
    inv:AddItem("StorageNetwork2.SmartCrate")
    inv:AddItem("StorageNetwork2.SmartCrate")
    inv:AddItem("StorageNetwork2.SmartFridge")
    inv:AddItem("StorageNetwork2.SmartIncinerator")
    inv:AddItem("StorageNetwork2.SmartWorkbench")
    if not SN2_IsWirelessEnabled or SN2_IsWirelessEnabled() then
        inv:AddItem("StorageNetwork2.SmartWirelessStation")
        inv:AddItem("StorageNetwork2.SmartWirelessTerminal")
    end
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
            if placingType == "TERMINAL" or placingType == "FRIDGE" or placingType == "INCINERATOR" or placingType == "WORKBENCH" or placingType == "WIRELESS_STATION" then
                if crateCount > 0 then
                    return false
                end
            elseif placingType == "CRATE" then
                if crateCount >= 3 then
                    return false
                end
            end
        end
        return origCanPlaceInternal(self, _character, _square, _item, _forceTypeObject)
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
            if StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(_object) then
                StorageNetwork2.toggleDiscoMode(_object)
                sn2DiscoRunning = StorageNetwork2.hasAnyDiscoActive and StorageNetwork2.hasAnyDiscoActive() or false
            end
            if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
                SN2WorkbenchJobManager.stopJob(_object, nil)
            end
            if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == _object then
                SN2TerminalWindow.instance:close()
            end
            local md = _object:getModData()
            if md and md.sn2NetworkId then
                if _character and _character.getInventory then
                    StorageNetwork2.removeTerminalBattery(_object, _character:getInventory())
                end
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
            notifyRefreshAtSquare(_square)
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
                        if devType == "TERMINAL" then
                            notifyTerminalClaimed(cand, _character)
                        end
                        break
                    end
                end
            end
            if StorageNetwork2 then
                notifyRefreshAtSquare(_square)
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
            notifyRefreshAtSquare(_square)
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
            if StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(_object) then
                StorageNetwork2.toggleDiscoMode(_object)
                sn2DiscoRunning = StorageNetwork2.hasAnyDiscoActive and StorageNetwork2.hasAnyDiscoActive() or false
            end
            if SN2WorkbenchJobManager and SN2WorkbenchJobManager.stopJob then
                SN2WorkbenchJobManager.stopJob(_object, nil)
            end
            if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == _object then
                SN2TerminalWindow.instance:close()
            end
            local md = _object:getModData()
            if md and md.sn2NetworkId then
                if _character and _character.getInventory then
                    StorageNetwork2.removeTerminalBattery(_object, _character:getInventory())
                end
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
            notifyRefreshAtSquare(_square)
        end
        return added
    end
end

-- Native B42 Build Menu Callbacks (SN2BuildCallbacks) live in:
-- media/lua/shared/StorageNetwork2/SN2_BuildCallbacks.lua
-- so both client and dedicated server execute the same validation & OnCreate.

-- ============================================================================
-- Lifecycle & Context Menu Hooks
-- ============================================================================
local function ensureSpritesEarly()
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
    end
end

local pendingMpRefresh = {}
local pendingMpRefreshDueMs = 0
local pendingMpRefreshTickHooked = false
local onSN2PendingMpRefreshTick

local function scheduleMpRefreshSquare(square, delayMs)
    if not square then return end
    local x, y, z = square:getX(), square:getY(), square:getZ()
    local key = tostring(x) .. "," .. tostring(y) .. "," .. tostring(z)
    pendingMpRefresh[key] = { x = x, y = y, z = z }
    local now = getTimestampMs and getTimestampMs() or 0
    local targetDue = now + (delayMs or 350)
    if targetDue > pendingMpRefreshDueMs then
        pendingMpRefreshDueMs = targetDue
    end
    if not pendingMpRefreshTickHooked and Events.OnTick then
        pendingMpRefreshTickHooked = true
        Events.OnTick.Add(onSN2PendingMpRefreshTick)
    end
end

onSN2PendingMpRefreshTick = function()
    local now = getTimestampMs and getTimestampMs() or 0
    if now < pendingMpRefreshDueMs then
        return
    end
    local p = (getSpecificPlayer and getSpecificPlayer(0)) or (getPlayer and getPlayer())
    if not p then
        pendingMpRefreshDueMs = now + 300
        return
    end
    local batch = pendingMpRefresh
    pendingMpRefresh = {}
    if pendingMpRefreshTickHooked and Events.OnTick then
        Events.OnTick.Remove(onSN2PendingMpRefreshTick)
        pendingMpRefreshTickHooked = false
    end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        -- Deduplicate by nearby cluster (at most one refreshNet per terminal / square)
        for _, pos in pairs(batch) do
            SN2Net.notify("refreshNet", { x = pos.x, y = pos.y, z = pos.z })
        end
    end
end

local function onSN2LoadGridsquare(square)
    if not square or not StorageNetwork2 then return end
    StorageNetwork2.ensureSpritesRegistered()
    local objs = square:getObjects()
    if not objs then return end
    local foundAny = false
    local foundTerminal = false
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        local t = getSN2DeviceType(obj)
        if t then
            foundAny = true
            local spr = obj:getSprite()
            local _, d, h = parseSpriteMeta(spr and spr:getName())
            initSN2ObjectMetadata(obj, t, d, h)
            if t == "TERMINAL" then
                foundTerminal = true
                if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then
                    StorageNetwork2.migrateLegacyTerminalIfNeeded(obj)
                end
                trackedTerminals[obj] = true
            end
        end
    end
    if foundAny then
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            if foundTerminal or next(pendingMpRefresh) == nil then
                scheduleMpRefreshSquare(square, 400)
            end
        else
            notifyRefreshAtSquare(square)
        end
    end
end

local function onSN2EveryOneMinute()
    if not StorageNetwork2 then return end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then return end
    local stale = {}
    for termObj, _ in pairs(trackedTerminals) do
        local sq = termObj and termObj.getSquare and termObj:getSquare()
        if not sq then
            table.insert(stale, termObj)
        elseif not SN2TransferFlicker.isActive(termObj)
                and not (SN2CraftWindow and SN2CraftWindow.isWorkbenchAnimating and SN2CraftWindow.isWorkbenchAnimating(termObj))
                and not (StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(termObj)) then
            StorageNetwork2.refreshNetworkAtSquare(sq)
        end
    end
    for _, obj in ipairs(stale) do
        trackedTerminals[obj] = nil
    end
end

local function onSN2DiscoTick()
    if not sn2DiscoRunning then return end
    if StorageNetwork2 and StorageNetwork2.tickDiscoModes then
        StorageNetwork2.tickDiscoModes()
        sn2DiscoRunning = StorageNetwork2.hasAnyDiscoActive and StorageNetwork2.hasAnyDiscoActive() or false
    else
        sn2DiscoRunning = false
    end
end

local function onSN2GameStart()
    trackedTerminals = {}
    sn2DiscoRunning = false
    if StorageNetwork2 and StorageNetwork2.clearDiscoModes then
        StorageNetwork2.clearDiscoModes()
    end
    if SN2Net and SN2Net.resetAll then
        SN2Net.resetAll()
    end
    if SN2TerminalWindow then
        SN2TerminalWindow.instance = nil
    end
    if SN2UpgradeWindow then
        SN2UpgradeWindow.instance = nil
    end
    if SN2MembersWindow then
        SN2MembersWindow.instance = nil
    end
    if SN2MemberInviteModal then
        SN2MemberInviteModal.instance = nil
    end
    if SN2Perf then
        SN2Perf.enabled = false
    end
    if SN2PerfWindow then
        SN2PerfWindow.instance = nil
    end
    if SN2CraftPanel then
        SN2CraftPanel.instance = nil
    end
    if SN2CraftInputPicker then
        SN2CraftInputPicker.instance = nil
    end
    if SN2CraftWindow then
        SN2CraftWindow.activeSession = nil
    end
    if SN2WorkbenchJobManager and SN2WorkbenchJobManager.resetAll then
        SN2WorkbenchJobManager.resetAll()
    end
    if SN2TransferFlicker and SN2TransferFlicker.resetAll then
        SN2TransferFlicker.resetAll()
    end
    if StorageNetwork2 then
        if StorageNetwork2.setPerfMonitorEnabled then
            StorageNetwork2.setPerfMonitorEnabled(false)
        end
        StorageNetwork2.onGameStart()
    else
        print("[StorageNetwork2] WARNING: Java API 'StorageNetwork2' is not available. Is ZombieBuddy active?")
    end
    if SN2_EnsureDeferredHooks then
        SN2_EnsureDeferredHooks()
    end
    local localPlayer = getSpecificPlayer and getSpecificPlayer(0) or (getPlayer and getPlayer())
    if localPlayer then
        syncTraitsForPlayer(localPlayer)
    end
end

local function onSN2CreatePlayer(playerIndex, player)
    if player then
        syncTraitsForPlayer(player)
        if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
            for termObj, _ in pairs(trackedTerminals) do
                local sq = termObj and termObj.getSquare and termObj:getSquare()
                if sq then
                    scheduleMpRefreshSquare(sq, 600)
                end
            end
            if next(pendingMpRefresh) ~= nil then
                local now = getTimestampMs and getTimestampMs() or 0
                pendingMpRefreshDueMs = math.max(pendingMpRefreshDueMs, now + 600)
                if not pendingMpRefreshTickHooked and Events.OnTick then
                    pendingMpRefreshTickHooked = true
                    Events.OnTick.Add(onSN2PendingMpRefreshTick)
                end
            end
        end
    end
end

local function onSN2Save()
    if StorageNetwork2 then
        StorageNetwork2.saveIfDirty()
    end
end

local function collectWirelessTerminalsFromContainer(container, outList, visited)
    if not container or visited[container] then return end
    visited[container] = true
    local items = container:getItems()
    if not items then return end
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it then
            if it:getFullType() == "StorageNetwork2.SmartWirelessTerminal" then
                table.insert(outList, it)
            elseif instanceof(it, "InventoryContainer") and it.getInventory then
                collectWirelessTerminalsFromContainer(it:getInventory(), outList, visited)
            end
        end
    end
end

local function findPlayerWirelessTerminals(player)
    local out = {}
    if not player or not player.getInventory then return out end
    collectWirelessTerminalsFromContainer(player:getInventory(), out, {})
    return out
end

local function collectSupportedBatteriesFromContainer(container, outList, visited)
    if not container or visited[container] or not StorageNetwork2 then return end
    visited[container] = true
    local items = container:getItems()
    if not items then return end
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it then
            if StorageNetwork2.getSupportedTerminalBatteryMultiplier(it) > 0
                    and StorageNetwork2.getWirelessBatteryLevel(it) > 0.0001 then
                table.insert(outList, it)
            elseif instanceof(it, "InventoryContainer") and it.getInventory then
                collectSupportedBatteriesFromContainer(it:getInventory(), outList, visited)
            end
        end
    end
end

local function findSupportedTerminalBatteries(player)
    local out = {}
    if not player or not player.getInventory then return out end
    collectSupportedBatteriesFromContainer(player:getInventory(), out, {})
    return out
end

local function getWirelessTerminalOpenStatus(item)
    if not StorageNetwork2 or not item then
        return false, getText("UI_SN2_NoBackend")
    end
    if SN2_IsWirelessEnabled and not SN2_IsWirelessEnabled() then
        return false, getText("UI_SN2_WirelessDisabled")
    end
    local md = item:getModData()
    local netId = md and md.sn2NetworkId
    if not netId or netId == "" then
        return false, getText("UI_SN2_WirelessUnbound")
    end
    local bat = StorageNetwork2.getWirelessBatteryLevel(item)
    if bat <= 0.0001 then
        return false, getText("UI_SN2_WirelessBatteryEmpty")
    end
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        return true
    end
    local st = StorageNetwork2.inspectTerminalState(netId)
    if not st or not st.valid then
        return false, getText("UI_SN2_WirelessNotFound")
    end
    if st.conflict then
        return false, getText("UI_SN2_CtxConflictTip", tostring(math.floor(st.terminalCount or 2)))
    end
    if not st.powered then
        return false, getText("UI_SN2_CtxNoPowerTip")
    end
    if not st.hasWirelessStation then
        return false, getText("UI_SN2_WirelessNoStation")
    end
    return true, nil, st
end

function SN2_TryOpenWirelessTerminal(playerNum, item)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not item then return false end
    local ok, errMsg = getWirelessTerminalOpenStatus(item)
    if not ok then
        player:Say(tostring(errMsg or ""))
        return false
    end
    SN2TerminalWindow.openForWireless(playerNum or 0, item)
    return true
end

local function bindWirelessItemToTerminal(player, terminalObj, wItem)
    if not player or not terminalObj or not wItem or not StorageNetwork2 then return end
    local tSq = terminalObj:getSquare()
    if not tSq then return end
    local openDist = SN2_GetInteractRange and SN2_GetInteractRange() or OPEN_MAX_DIST
    local dx = player:getX() - (tSq:getX() + 0.5)
    local dy = player:getY() - (tSq:getY() + 0.5)
    local dz = math.abs(player:getZ() - tSq:getZ())
    if dz > 0 or (dx * dx + dy * dy) > (openDist * openDist) then
        player:Say(getText("UI_SN2_CtxTooFar"))
        return
    end
    local function handleBindRes(res)
        if res and res.ok then
            local wMd = wItem:getModData()
            if wMd then
                if res.networkId and res.networkId ~= "" then
                    wMd.sn2NetworkId = tostring(res.networkId)
                end
                wMd.sn2BoundX = math.floor(res.x or tSq:getX())
                wMd.sn2BoundY = math.floor(res.y or tSq:getY())
                wMd.sn2BoundZ = math.floor(res.z or tSq:getZ())
            end
            local msg = getText("UI_SN2_WirelessBoundSuccess",
                tostring(math.floor(res.x or tSq:getX())),
                tostring(math.floor(res.y or tSq:getY())),
                tostring(math.floor(res.z or tSq:getZ())))
            if not res.hasWirelessStation then
                msg = msg .. " " .. getText("UI_SN2_WirelessBoundNeedStation")
            end
            player:Say(msg)
        elseif res and res.reason == "SAFEHOUSE_DENIED" then
            player:Say(getText("UI_SN2_SafehouseDenied"))
        elseif res and res.reason == "NOT_MEMBER" then
            player:Say(getText("UI_SN2_NotMember"))
        else
            player:Say(getText("UI_SN2_ErrActionFailed", tostring((res and res.reason) or "UNKNOWN")))
        end
    end

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.request("bindWireless", {
            tx = tSq:getX(),
            ty = tSq:getY(),
            tz = tSq:getZ(),
            wirelessItemId = wItem:getID(),
        }, handleBindRes)
        return
    end

    local res = StorageNetwork2.bindWirelessTerminal(terminalObj, wItem)
    handleBindRes(res)
end

function SN2_TryOpenPhysicalTerminal(playerNum, targetObj)
    local player = getSpecificPlayer(playerNum or 0)
    if not player or not targetObj or not StorageNetwork2 then return false end
    local tSq = targetObj:getSquare()
    if not tSq then return false end

    local st = StorageNetwork2.inspectTerminalState(targetObj)
    if not SN2TransferFlicker.isActive(targetObj)
            and not (SN2CraftWindow and SN2CraftWindow.isWorkbenchAnimating and SN2CraftWindow.isWorkbenchAnimating(targetObj))
            and not (StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(targetObj)) then
        notifyRefreshAtSquare(tSq)
    end

    if st and st.conflict then
        player:Say(getText("UI_SN2_CtxConflictTip", tostring(math.floor(st.terminalCount or 2))))
        return false
    end
    if not (st and st.powered) then
        player:Say(getText("UI_SN2_CtxNoPowerTip"))
        return false
    end

    local openDist = SN2_GetInteractRange and SN2_GetInteractRange() or OPEN_MAX_DIST
    local dx = player:getX() - (tSq:getX() + 0.5)
    local dy = player:getY() - (tSq:getY() + 0.5)
    local dz = math.abs(player:getZ() - tSq:getZ())
    if dz > 0 or (dx * dx + dy * dy) > (openDist * openDist) then
        player:Say(getText("UI_SN2_CtxTooFar"))
        return false
    end

    SN2TerminalWindow.openForObject(playerNum or 0, targetObj)
    return true
end

local function onSN2FillWorldContextMenu(playerNum, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local solidObj = findSolidDeviceInObjects(worldobjects)
    local cableObj = findCableInObjects(worldobjects)
    local solidType = solidObj and getSN2DeviceType(solidObj) or nil
    local mx = getMouseX and getMouseX() or nil
    local my = getMouseY and getMouseY() or nil
    local termHit = findTerminalAtScreenClick(playerNum, worldobjects, mx, my)
    if termHit then
        solidObj = termHit
        solidType = "TERMINAL"
    end

    -- 1) Top-level Terminal Interaction (Open / Power / Conflict)
    if solidObj and solidType == "TERMINAL" and StorageNetwork2 then
        local st = StorageNetwork2.inspectTerminalState(solidObj)
        if not SN2TransferFlicker.isActive(solidObj)
                and not (SN2CraftWindow and SN2CraftWindow.isWorkbenchAnimating and SN2CraftWindow.isWorkbenchAnimating(solidObj))
                and not (StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(solidObj)) then
            notifyRefreshAtSquare(solidObj:getSquare())
        end

        if st and st.conflict then
            local opt = context:addOption(getText("UI_SN2_CtxOpenTerminalConflict"), nil, nil)
            opt.notAvailable = true
            local tip = ISWorldObjectContextMenu.addToolTip()
            tip.description = getText("UI_SN2_CtxConflictTip", tostring(math.floor(st.terminalCount or 2)))
            opt.toolTip = tip
        elseif st and st.powered then
            context:addOption(getText("UI_SN2_CtxOpenTerminal"), solidObj, function(targetObj)
                SN2_TryOpenPhysicalTerminal(playerNum, targetObj)
            end)
        else
            local opt = context:addOption(getText("UI_SN2_CtxOpenTerminalNoPower"), nil, nil)
            opt.notAvailable = true
            local tip = ISWorldObjectContextMenu.addToolTip()
            tip.description = getText("UI_SN2_CtxNoPowerTip")
            opt.toolTip = tip
        end

        if (not SN2_IsWirelessEnabled or SN2_IsWirelessEnabled()) and not (st and st.conflict) then
            local wirelessList = findPlayerWirelessTerminals(player)
            if #wirelessList == 1 then
                context:addOption(getText("UI_SN2_CtxBindWireless"), solidObj, function(targetObj)
                    bindWirelessItemToTerminal(player, targetObj, wirelessList[1])
                end)
            elseif #wirelessList > 1 then
                local bindOpt = context:addOption(getText("UI_SN2_CtxBindWireless"), nil, nil)
                local bindSub = ISContextMenu:getNew(context)
                context:addSubMenu(bindOpt, bindSub)
                for idx, wItem in ipairs(wirelessList) do
                    local pct = math.floor(StorageNetwork2.getWirelessBatteryLevel(wItem) * 100 + 0.5)
                    local wMd = wItem:getModData()
                    local tag = (wMd and wMd.sn2NetworkId and wMd.sn2NetworkId ~= "")
                        and getText("UI_SN2_WirelessTagBound", tostring(pct) .. "%")
                        or getText("UI_SN2_WirelessTagUnbound", tostring(pct) .. "%")
                    bindSub:addOption("#" .. tostring(idx) .. " " .. wItem:getDisplayName() .. " " .. tag, solidObj, function(targetObj)
                        bindWirelessItemToTerminal(player, targetObj, wItem)
                    end)
                end
            end
        end

        -- Backup battery management (Small Battery / Car Battery / Deep-Cycle Battery)
        if st and st.hasBackupBattery then
            local pct = math.floor((st.backupBatteryCharge or 0) * 100 + 0.5)
            local batName = (st.backupBatteryName and st.backupBatteryName ~= "") and st.backupBatteryName or getText("UI_SN2_TermBatteryFallbackName")
            context:addOption(getText("UI_SN2_CtxRemoveTermBattery", tostring(batName), tostring(pct) .. "%"), solidObj, function(targetObj)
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
                if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
                    SN2Net.request("removeBattery", {
                        tx = tSq:getX(),
                        ty = tSq:getY(),
                        tz = tSq:getZ(),
                    }, function(rRes)
                        if rRes and rRes.ok then
                            player:Say(getText("UI_SN2_TermBatteryRemoved", tostring(rRes.name or batName)))
                            if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                                SN2TerminalWindow.instance:refreshData()
                            end
                        elseif rRes and rRes.reason == "SAFEHOUSE_DENIED" then
                            player:Say(getText("UI_SN2_SafehouseDenied"))
                        elseif rRes and rRes.reason == "NOT_MEMBER" then
                            player:Say(getText("UI_SN2_NotMember"))
                        end
                    end)
                    return
                end
                local rRes = StorageNetwork2.removeTerminalBattery(targetObj, player:getInventory())
                if rRes and rRes.ok then
                    player:Say(getText("UI_SN2_TermBatteryRemoved", tostring(rRes.name or batName)))
                    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                        SN2TerminalWindow.instance:refreshData()
                    end
                end
            end)
        else
            local function tryInstallTerminalBattery(targetObj, bItem)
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
                if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
                    SN2Net.request("installBattery", {
                        tx = tSq:getX(),
                        ty = tSq:getY(),
                        tz = tSq:getZ(),
                        batteryItemId = bItem:getID(),
                    }, function(iRes)
                        if iRes and iRes.ok then
                            player:Say(getText("UI_SN2_TermBatteryInstalled", tostring(iRes.name or bItem:getDisplayName())))
                            if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                                SN2TerminalWindow.instance:refreshData()
                            end
                        elseif iRes and iRes.reason == "SAFEHOUSE_DENIED" then
                            player:Say(getText("UI_SN2_SafehouseDenied"))
                        elseif iRes and iRes.reason == "NOT_MEMBER" then
                            player:Say(getText("UI_SN2_NotMember"))
                        end
                    end)
                    return
                end
                local iRes = StorageNetwork2.installTerminalBattery(targetObj, bItem)
                if iRes and iRes.ok then
                    player:Say(getText("UI_SN2_TermBatteryInstalled", tostring(iRes.name or bItem:getDisplayName())))
                    if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                        SN2TerminalWindow.instance:refreshData()
                    end
                end
            end
            local bats = findSupportedTerminalBatteries(player)
            if #bats == 1 then
                local bItem = bats[1]
                local pct = math.floor(StorageNetwork2.getWirelessBatteryLevel(bItem) * 100 + 0.5)
                context:addOption(getText("UI_SN2_CtxInsertTermBatteryOne", tostring(bItem:getDisplayName()), tostring(pct) .. "%"), solidObj, function(targetObj)
                    tryInstallTerminalBattery(targetObj, bItem)
                end)
            elseif #bats > 1 then
                local batOpt = context:addOption(getText("UI_SN2_CtxInsertTermBattery"), nil, nil)
                local batSub = ISContextMenu:getNew(context)
                context:addSubMenu(batOpt, batSub)
                for idx, bItem in ipairs(bats) do
                    local pct = math.floor(StorageNetwork2.getWirelessBatteryLevel(bItem) * 100 + 0.5)
                    batSub:addOption("#" .. tostring(idx) .. " " .. tostring(bItem:getDisplayName()) .. " (" .. tostring(pct) .. "%)", solidObj, function(targetObj)
                        tryInstallTerminalBattery(targetObj, bItem)
                    end)
                end
            end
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

        if targetSq then
            subMenu:addOption(getText("UI_SN2_CtxPlaceTerminal"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "TERMINAL") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceCrate"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "CRATE") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceFridge"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "FRIDGE") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceIncinerator"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "INCINERATOR") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceWorkbench"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "WORKBENCH") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceWirelessStation"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "WIRELESS_STATION") end)
            subMenu:addOption(getText("UI_SN2_CtxPlaceCable"), targetSq, function(sq) placeDeviceAtSquare(player, sq, "CABLE") end)
        end

        if solidObj and solidType == "TERMINAL" and StorageNetwork2 and StorageNetwork2.toggleDiscoMode then
            local discoOn = StorageNetwork2.isDiscoMode and StorageNetwork2.isDiscoMode(solidObj)
            subMenu:addOption(getText(discoOn and "UI_SN2_CtxDiscoOff" or "UI_SN2_CtxDiscoOn"), solidObj, function(obj)
                local active = StorageNetwork2.toggleDiscoMode(obj)
                sn2DiscoRunning = StorageNetwork2.hasAnyDiscoActive and StorageNetwork2.hasAnyDiscoActive() or false
                if not active and SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
                    notifyRefreshAtSquare(obj:getSquare())
                end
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
    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local unwrapped = ISInventoryPane.getActualItems(items)
    if not unwrapped or #unwrapped == 0 then return end

    -- 1) Smart Personal Wireless Terminal: Open option (available anywhere)
    if #unwrapped == 1 and unwrapped[1] and unwrapped[1]:getFullType() == "StorageNetwork2.SmartWirelessTerminal" then
        local wItem = unwrapped[1]
        local ok, errMsg = getWirelessTerminalOpenStatus(wItem)
        local opt = context:addOption(getText("UI_SN2_CtxOpenWireless"), wItem, function(targetItem)
            SN2_TryOpenWirelessTerminal(playerNum, targetItem)
        end)
        local md = wItem:getModData()
        local pct = math.floor(StorageNetwork2.getWirelessBatteryLevel(wItem) * 100 + 0.5)
        local tipDesc = getText("UI_SN2_WirelessTipBattery", tostring(pct) .. "%")
        if md and md.sn2NetworkId and md.sn2NetworkId ~= "" and md.sn2BoundX then
            tipDesc = tipDesc .. "\n" .. getText("UI_SN2_WirelessTipBoundCoords",
                tostring(math.floor(md.sn2BoundX)),
                tostring(math.floor(md.sn2BoundY)),
                tostring(math.floor(md.sn2BoundZ or 0)))
        else
            tipDesc = tipDesc .. "\n" .. getText("UI_SN2_WirelessUnbound")
        end
        if not ok then
            opt.notAvailable = true
            tipDesc = tipDesc .. "\n" .. tostring(errMsg or "")
        end
        local tip = ISWorldObjectContextMenu.addToolTip()
        tip.description = tipDesc
        opt.toolTip = tip
    end

    -- 2) Deposit into open terminal window
    local termWin = SN2TerminalWindow.instance
    if not (termWin and termWin:getIsVisible() and termWin.terminalObj) then
        return
    end

    local eligibleDeposit = {}
    for _, item in ipairs(unwrapped) do
        if item and item ~= termWin.wirelessItem and not SN2_IsDepositBlockedByEquip(player, item) then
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
if Events.OnCreatePlayer then
    Events.OnCreatePlayer.Add(onSN2CreatePlayer)
end
Events.OnSave.Add(onSN2Save)
Events.LoadGridsquare.Add(onSN2LoadGridsquare)
Events.EveryOneMinute.Add(onSN2EveryOneMinute)
Events.OnTick.Add(onSN2DiscoTick)
Events.OnFillWorldObjectContextMenu.Add(onSN2FillWorldContextMenu)
Events.OnFillInventoryObjectContextMenu.Add(onSN2FillInventoryContextMenu)

if ISInventoryPane and not SN2_InventoryDblClickHooked then
    SN2_InventoryDblClickHooked = true

    local origDoContextualDblClick = ISInventoryPane.doContextualDblClick
    function ISInventoryPane:doContextualDblClick(item)
        if item and item:getFullType() == "StorageNetwork2.SmartWirelessTerminal" then
            SN2_TryOpenWirelessTerminal(self.player, item)
            return
        end
        return origDoContextualDblClick(self, item)
    end

    local origOnMouseDoubleClick = ISInventoryPane.onMouseDoubleClick
    function ISInventoryPane:onMouseDoubleClick(x, y)
        if self.items and self.mouseOverOption and self.previousMouseUp == self.mouseOverOption then
            local playerObj = getSpecificPlayer(self.player)
            local entry = self.items[self.mouseOverOption]
            local targetItem = nil
            if entry and not instanceof(entry, "InventoryItem") then
                if x >= self.column2 and entry.items and entry.items[2] then
                    targetItem = entry.items[2]
                end
            elseif entry and instanceof(entry, "InventoryItem") then
                targetItem = entry
            end
            if targetItem and targetItem:getFullType() == "StorageNetwork2.SmartWirelessTerminal" then
                local cont = targetItem:getContainer()
                if cont and playerObj and (cont == playerObj:getInventory() or (cont.isInCharacterInventory and cont:isInCharacterInventory(playerObj))) then
                    SN2_TryOpenWirelessTerminal(self.player, targetItem)
                    self.previousMouseUp = nil
                    return
                end
            end
        end
        return origOnMouseDoubleClick(self, x, y)
    end
end

function SN2_EnsureDeferredHooks()
    if ISHotbar and not SN2_HotbarHooked then
        SN2_HotbarHooked = true
        local origActivateSlot = ISHotbar.activateSlot
        function ISHotbar:activateSlot(slotIndex)
            local item = self.attachedItems and self.attachedItems[slotIndex]
            if item and item:getFullType() == "StorageNetwork2.SmartWirelessTerminal" then
                local playerNum = self.playerNum or (self.chr and self.chr:getPlayerNum()) or 0
                local win = SN2TerminalWindow and SN2TerminalWindow.instance
                if win and win:getIsVisible() and win.wirelessItem == item then
                    win:close()
                else
                    SN2_TryOpenWirelessTerminal(playerNum, item)
                end
                return
            end
            return origActivateSlot(self, slotIndex)
        end
    end

    if ISObjectClickHandler and not SN2_ObjectClickHooked then
        SN2_ObjectClickHooked = true
        local origDoClick = ISObjectClickHandler.doClick
        ISObjectClickHandler.doClick = function(object, x, y)
            if object and not getCore():isTutorial() then
                local speed = UIManager.getSpeedControls() and UIManager.getSpeedControls():getCurrentGameSpeed()
                local isPaused = (speed == 0)
                local numPlayers = (getNumActivePlayers and getNumActivePlayers()) or 1
                local cell = getCell()
                for playerNum = 0, numPlayers - 1 do
                    local playerObj = getSpecificPlayer(playerNum)
                    local drag = cell and cell:getDrag(playerNum) or nil
                    if not isPaused and playerObj and playerObj:isAlive() and not playerObj:isAiming() and drag == nil then
                        local hit = findTerminalAtScreenClick(playerNum, { object }, x, y)
                        if hit and getSN2DeviceType(hit) == "TERMINAL" then
                            local sq = hit:getSquare()
                            if sq and sq:isSeen(playerNum) then
                                SN2_TryOpenPhysicalTerminal(playerNum, hit)
                                return
                            end
                        end
                    end
                end
            end
            return origDoClick(object, x, y)
        end
    end
end

SN2_EnsureDeferredHooks()
