-- ============================================================================
-- SN2_BuildCallbacks.lua (shared)
-- Native B42 Build Menu & CraftRecipe Callbacks (ISBuildIsoEntity OnIsValid /
-- OnCreate, CraftRecipe OnTest). Placed in media/lua/shared so BOTH client and
-- dedicated server execute the exact same validation and creation logic.
-- ============================================================================

SN2BuildCallbacks = SN2BuildCallbacks or {}

local DIR_ORDER = { "s", "e", "n", "w" }

local DEVICE_META = {
    TERMINAL = {
        displayName = "SN2 Smart Storage Terminal",
        solid = true,
    },
    CRATE = {
        displayName = "SN2 Smart Crate",
        solid = true,
    },
    FRIDGE = {
        displayName = "SN2 Smart Fridge",
        solid = true,
    },
    INCINERATOR = {
        displayName = "SN2 Smart Incinerator",
        solid = true,
    },
    WORKBENCH = {
        displayName = "SN2 Smart Workbench",
        solid = true,
    },
    WIRELESS_STATION = {
        displayName = "SN2 Smart Wireless Station",
        solid = true,
    },
    CABLE = {
        displayName = "SN2 Smart Cable",
        solid = false,
    },
}

local function isWirelessEnabledShared()
    if SN2_IsWirelessEnabled then
        return SN2_IsWirelessEnabled()
    end
    local sb = SandboxVars and SandboxVars.StorageNetwork2
    if sb and sb.EnableWirelessTerminal ~= nil then
        return sb.EnableWirelessTerminal == true
    end
    return true
end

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
    local bySprite = parseSpriteMeta(sprName)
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

function SN2BuildCallbacks.wirelessStationOnIsValid(params)
    if not isWirelessEnabledShared() then
        return false
    end
    return SN2BuildCallbacks.solidOnIsValid(params)
end

function SN2BuildCallbacks.wirelessCraftOnTest(item, character)
    if not isWirelessEnabledShared() then
        return false
    end
    return true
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
        local md = obj:getModData()
        md.sn2Type = devType
        md.sn2Dir = devDir or md.sn2Dir or "s"
        if devType == "WORKBENCH" then
            md.sn2Half = (devHalf ~= nil) and devHalf or (md.sn2Half or 0)
        end
        if instanceof(obj, "IsoThumpable") and DEVICE_META[devType].solid then
            obj:setIsThumpable(true)
            obj:setCanPassThrough(false)
            obj:setBlockAllTheSquare(true)
            if obj:getMaxHealth() <= 0 then
                obj:setMaxHealth(300)
                obj:setHealth(300)
            end
        end
        if devType == "TERMINAL" then
            md.sn2Terminal = true
            if (not md.sn2NetworkId or md.sn2NetworkId == "") and StorageNetwork2 and StorageNetwork2.allocateNetworkId then
                md.sn2NetworkId = StorageNetwork2.allocateNetworkId()
            end
            if SN2_TrackTerminal then
                SN2_TrackTerminal(obj)
            end
        end

        local builder = (params and params.character) or (getPlayer and getPlayer() or nil)
        local sq = obj:getSquare()

        if isServer and isServer() then
            if devType == "TERMINAL" and builder and StorageNetwork2 and StorageNetwork2.registerTerminalCreator then
                StorageNetwork2.registerTerminalCreator(obj, builder)
            end
            if sq and StorageNetwork2 and StorageNetwork2.serverRefreshNetworkAt then
                local info = StorageNetwork2.serverRefreshNetworkAt(sq:getX(), sq:getY(), sq:getZ())
                if info and info.ok and sendServerCommand then
                    sendServerCommand("SN2", "netVisuals", {
                        x = info.x,
                        y = info.y,
                        z = info.z,
                        lightMode = info.lightMode,
                        wbPowered = info.wbPowered,
                        networkId = info.networkId,
                    })
                end
            end
        elseif isClient and isClient() then
            if sq and SN2Net and SN2Net.notify then
                if devType == "TERMINAL" then
                    SN2Net.notify("claimTerminal", { x = sq:getX(), y = sq:getY(), z = sq:getZ(), tx = sq:getX(), ty = sq:getY(), tz = sq:getZ() })
                end
                SN2Net.notify("refreshNet", { x = sq:getX(), y = sq:getY(), z = sq:getZ() })
            end
        else
            -- Singleplayer
            if devType == "TERMINAL" and builder and StorageNetwork2 and StorageNetwork2.registerTerminalCreator then
                StorageNetwork2.registerTerminalCreator(obj, builder)
            end
            if sq and StorageNetwork2 and StorageNetwork2.refreshNetworkAtSquare then
                StorageNetwork2.refreshNetworkAtSquare(sq)
            end
        end
    end
    return nil
end
