require "StorageNetwork2/SN2_TerminalUI"

local OPEN_MAX_DIST = 3.5
local DIR_ORDER = { "s", "e", "n", "w" }
local trackedTerminals = {}

local function nextDirection(dir)
    for i = 1, #DIR_ORDER do
        if DIR_ORDER[i] == dir then
            return DIR_ORDER[(i % #DIR_ORDER) + 1]
        end
    end
    return "s"
end

local function isTerminalObject(obj)
    if not obj or not obj.getModData then return false end
    local md = obj:getModData()
    return md ~= nil and md.sn2Terminal == true
end

local function syncTerminalVisual(termObj)
    if not termObj or not StorageNetwork2 then return end
    local sq = termObj:getSquare()
    if not sq then return end
    local md = termObj:getModData()
    local dir = (md and md.sn2Dir) or "s"
    if md and not md.sn2Dir then
        md.sn2Dir = dir
    end
    local powered = SN2_SquareHasPower(sq)
    StorageNetwork2.applyTerminalSprite(termObj, dir, powered)
    trackedTerminals[termObj] = true
end

local function findTerminalOnSquare(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    if not objs then return nil end
    for i = 0, objs:size() - 1 do
        local cand = objs:get(i)
        if isTerminalObject(cand) then
            return cand
        end
    end
    return nil
end

local function findTerminalInObjects(worldobjects)
    if not worldobjects then return nil end
    local checkedSquares = {}
    local clickedSquares = {}
    for _, obj in ipairs(worldobjects) do
        if isTerminalObject(obj) then
            return obj
        end
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not checkedSquares[sq] then
            checkedSquares[sq] = true
            table.insert(clickedSquares, sq)
            local hit = findTerminalOnSquare(sq)
            if hit then return hit end
        end
    end
    -- Tall 128x256 sprites visually cover the tile behind them (x-1, y-1),
    -- so if the player right-clicks the CRT monitor area, check the foreground tile (x+1, y+1).
    local cell = getCell()
    if cell then
        for _, sq in ipairs(clickedSquares) do
            local fgSq = cell:getGridSquare(sq:getX() + 1, sq:getY() + 1, sq:getZ())
            local hit = findTerminalOnSquare(fgSq)
            if hit then return hit end
        end
    end
    return nil
end

local function placeTerminalAtSquare(square)
    if not square then return end
    local powered = SN2_SquareHasPower(square)
    local spriteName = "appliances_com_01_72"
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
        spriteName = StorageNetwork2.getTerminalSpriteName("s", powered)
    end
    local cell = getCell()
    local obj = IsoThumpable.new(cell, square, spriteName, false, nil)
    obj:setName("AE2 Virtual Storage Terminal")
    obj:setCanPassThrough(false)
    obj:setBlockAllTheSquare(true)
    obj:setIsThumpable(false)
    local md = obj:getModData()
    md.sn2Terminal = true
    md.sn2Dir = "s"
    square:AddSpecialObject(obj)
    syncTerminalVisual(obj)
    square:RecalcProperties()
    if isClient() and obj.transmitCompleteItemToServer then
        obj:transmitCompleteItemToServer()
    end
end

local function rotateTerminalObject(termObj)
    if not termObj then return end
    local md = termObj:getModData()
    local curDir = (md and md.sn2Dir) or "s"
    md.sn2Dir = nextDirection(curDir)
    syncTerminalVisual(termObj)
end

local function removeTerminalObject(termObj)
    if not termObj then return end
    trackedTerminals[termObj] = nil
    if SN2TerminalWindow.instance and SN2TerminalWindow.instance.terminalObj == termObj then
        SN2TerminalWindow.instance:close()
    end
    local sq = termObj:getSquare()
    if sq then
        if isClient() and sq.transmitRemoveItemFromSquare then
            sq:transmitRemoveItemFromSquare(termObj)
        end
        sq:RemoveTileObject(termObj)
    end
end

local function onSN2LoadGridsquare(square)
    if not square then return end
    local objs = square:getObjects()
    if not objs then return end
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        if isTerminalObject(obj) then
            syncTerminalVisual(obj)
        end
    end
end

local function onSN2EveryOneMinute()
    if not StorageNetwork2 then return end
    local stale = {}
    for termObj, _ in pairs(trackedTerminals) do
        local sq = termObj and termObj.getSquare and termObj:getSquare()
        if not sq then
            table.insert(stale, termObj)
        else
            syncTerminalVisual(termObj)
        end
    end
    for _, obj in ipairs(stale) do
        trackedTerminals[obj] = nil
    end
end

local function onSN2GameStart()
    trackedTerminals = {}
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

    local termObj = findTerminalInObjects(worldobjects)
    if termObj then
        syncTerminalVisual(termObj)
        local sq = termObj:getSquare()
        local powered = SN2_SquareHasPower(sq)
        if powered then
            context:addOption(getText("UI_SN2_CtxOpenTerminal"), termObj, function(targetObj)
                local tSq = targetObj:getSquare()
                if not tSq then return end
                local dx = player:getX() - (tSq:getX() + 0.5)
                local dy = player:getY() - (tSq:getY() + 0.5)
                local dz = math.abs(player:getZ() - tSq:getZ())
                if dz > 0 or (dx * dx + dy * dy) > (OPEN_MAX_DIST * OPEN_MAX_DIST) then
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

        context:addOption(getText("UI_SN2_CtxRotateTerminal"), termObj, function(targetObj)
            rotateTerminalObject(targetObj)
        end)

        context:addOption(getText("UI_SN2_CtxRemoveTerminal"), termObj, function(targetObj)
            removeTerminalObject(targetObj)
        end)
    else
        local firstObj = worldobjects and worldobjects[1]
        local sq = firstObj and firstObj.getSquare and firstObj:getSquare()
        if sq then
            context:addOption(getText("UI_SN2_CtxPlaceTerminal"), sq, function(targetSq)
                placeTerminalAtSquare(targetSq)
            end)
        end
    end
end

local function onSN2FillInventoryContextMenu(playerNum, context, items)
    -- Only show deposit / furniture-upgrade options when the terminal UI is currently open
    if not StorageNetwork2 then return end
    local termWin = SN2TerminalWindow.instance
    if not (termWin and termWin:getIsVisible()) then
        return
    end

    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local unwrapped = ISInventoryPane.getActualItems(items)
    if not unwrapped or #unwrapped == 0 then return end

    local eligibleDeposit = {}
    local eligibleUpgrades = {}

    for _, item in ipairs(unwrapped) do
        if item and not player:isEquipped(item) and not player:isAttachedItem(item) then
            table.insert(eligibleDeposit, item)
            local info = StorageNetwork2.inspectFurnitureUpgrade(item)
            if info and info.eligible then
                table.insert(eligibleUpgrades, { item = item, info = info })
            end
        end
    end

    -- 1) Deposit into active zone (Normal or Fridge)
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
            if not (win and win:getIsVisible()) then return end
            local zone = win:getActiveZone()
            local deposited = 0
            local rejectedOverweight = 0
            local lockedFridge = false
            local lastWeightStr = ""

            for _, it in ipairs(list) do
                local container = it:getContainer()
                if container then
                    local res = StorageNetwork2.depositItem(player, container, it, zone)
                    if res and res.ok then
                        deposited = deposited + 1
                    elseif res and res.reason == "ZONE_LOCKED" then
                        lockedFridge = true
                        break
                    elseif res and res.reason == "OVERWEIGHT" then
                        rejectedOverweight = rejectedOverweight + 1
                        lastWeightStr = string.format("%.2f / %.1f", res.currentWeight or 0, res.maxWeight or 0)
                    end
                end
            end

            if deposited > 0 then
                StorageNetwork2.save()
            end
            if lockedFridge then
                win.statusMessage = getText("UI_SN2_DepositFridgeLocked")
            elseif rejectedOverweight > 0 then
                win.statusMessage = getText(
                    "UI_SN2_DepositOverweight",
                    tostring(deposited),
                    tostring(rejectedOverweight),
                    lastWeightStr
                )
            elseif deposited > 0 then
                win.statusMessage = getText("UI_SN2_DepositDone", tostring(deposited))
            end
            win:refreshData()
        end)
    end

    -- 2) Consume Moveable furniture to upgrade terminal capacity / unlock trash
    if #eligibleUpgrades > 0 then
        local upgLabel
        if #eligibleUpgrades == 1 then
            local info = eligibleUpgrades[1].info
            if info.kind == "FRIDGE" then
                upgLabel = getText("UI_SN2_CtxAbsorbFridge", tostring(info.name), string.format("%.1f", info.bonusCapacity or 0))
            elseif info.kind == "TRASH" then
                upgLabel = getText("UI_SN2_CtxAbsorbTrash", tostring(info.name))
            else
                upgLabel = getText("UI_SN2_CtxAbsorbNormal", tostring(info.name), string.format("%.1f", info.bonusCapacity or 0))
            end
        else
            upgLabel = getText("UI_SN2_CtxAbsorbMany", tostring(#eligibleUpgrades))
        end

        context:addOption(upgLabel, eligibleUpgrades, function(list)
            local win = SN2TerminalWindow.instance
            if not (win and win:getIsVisible()) then return end

            local absorbed = 0
            local lastRes = nil
            for _, entry in ipairs(list) do
                local it = entry.item
                local container = it and it:getContainer()
                if container then
                    local res = StorageNetwork2.consumeFurnitureUpgrade(player, container, it)
                    if res and res.ok then
                        absorbed = absorbed + 1
                        lastRes = res
                    end
                end
            end

            if absorbed == 1 and lastRes then
                if lastRes.kind == "FRIDGE" then
                    win.statusMessage = getText(
                        "UI_SN2_AbsorbFridgeDone",
                        tostring(lastRes.name),
                        string.format("%.1f", lastRes.bonusCapacity or 0),
                        string.format("%.1f", lastRes.fridgeMaxWeight or 0)
                    )
                elseif lastRes.kind == "TRASH" then
                    win.statusMessage = getText("UI_SN2_AbsorbTrashDone", tostring(lastRes.name))
                else
                    win.statusMessage = getText(
                        "UI_SN2_AbsorbNormalDone",
                        tostring(lastRes.name),
                        string.format("%.1f", lastRes.bonusCapacity or 0),
                        string.format("%.1f", lastRes.normalMaxWeight or 0)
                    )
                end
            elseif absorbed > 1 and lastRes then
                win.statusMessage = getText(
                    "UI_SN2_AbsorbBatchDone",
                    tostring(absorbed),
                    string.format("%.1f", lastRes.normalMaxWeight or 0),
                    string.format("%.1f", lastRes.fridgeMaxWeight or 0)
                )
            end
            win:refreshData()
        end)
    end
end

Events.OnGameStart.Add(onSN2GameStart)
Events.OnSave.Add(onSN2Save)
Events.LoadGridsquare.Add(onSN2LoadGridsquare)
Events.EveryOneMinute.Add(onSN2EveryOneMinute)
Events.OnFillWorldObjectContextMenu.Add(onSN2FillWorldContextMenu)
Events.OnFillInventoryObjectContextMenu.Add(onSN2FillInventoryContextMenu)
