require "StorageNetwork2/SN2_TerminalUI"

local TERMINAL_SPRITE = "appliances_com_01_72"
local OPEN_MAX_DIST = 3.5

local function isTerminalObject(obj)
    if not obj or not obj.getModData then return false end
    local md = obj:getModData()
    return md ~= nil and md.sn2Terminal == true
end

local function findTerminalInObjects(worldobjects)
    if not worldobjects then return nil end
    local checkedSquares = {}
    for _, obj in ipairs(worldobjects) do
        if isTerminalObject(obj) then
            return obj
        end
        local sq = obj and obj.getSquare and obj:getSquare()
        if sq and not checkedSquares[sq] then
            checkedSquares[sq] = true
            local objs = sq:getObjects()
            if objs then
                for i = 0, objs:size() - 1 do
                    local cand = objs:get(i)
                    if isTerminalObject(cand) then
                        return cand
                    end
                end
            end
        end
    end
    return nil
end

local function placeTerminalAtSquare(square)
    if not square then return end
    local cell = getCell()
    local obj = IsoThumpable.new(cell, square, TERMINAL_SPRITE, false, nil)
    obj:setName("AE2 Virtual Storage Terminal")
    obj:setCanPassThrough(false)
    obj:setBlockAllTheSquare(false)
    obj:setIsThumpable(false)
    obj:getModData().sn2Terminal = true
    square:AddSpecialObject(obj)
    if isClient() and obj.transmitCompleteItemToServer then
        obj:transmitCompleteItemToServer()
    end
end

local function removeTerminalObject(termObj)
    if not termObj then return end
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

local function onSN2GameStart()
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

        context:addOption(getText("UI_SN2_CtxRemoveTerminal"), termObj, function(targetObj)
            removeTerminalObject(targetObj)
        end)
    else
        -- Allow placing a test terminal furniture on clicked square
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
    -- Only show "Put into Terminal" when the terminal UI is currently open
    if not StorageNetwork2 then return end
    if not (SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible()) then
        return
    end

    local player = getSpecificPlayer(playerNum)
    if not player then return end

    local unwrapped = ISInventoryPane.getActualItems(items)
    if not unwrapped or #unwrapped == 0 then return end

    local eligible = {}
    for _, item in ipairs(unwrapped) do
        if item and not player:isEquipped(item) and not player:isAttachedItem(item) then
            table.insert(eligible, item)
        end
    end
    if #eligible == 0 then return end

    local label = (#eligible == 1)
        and getText("UI_SN2_CtxDepositOne", tostring(eligible[1]:getDisplayName()))
        or getText("UI_SN2_CtxDepositMany", tostring(#eligible))

    context:addOption(label, eligible, function(list)
        local deposited = 0
        local rejectedOverweight = 0
        local lastWeightStr = ""
        for _, it in ipairs(list) do
            local container = it:getContainer()
            if container then
                local res = StorageNetwork2.depositItem(player, container, it)
                if res and res.ok then
                    deposited = deposited + 1
                elseif res and res.reason == "OVERWEIGHT" then
                    rejectedOverweight = rejectedOverweight + 1
                    lastWeightStr = string.format("%.2f / %.0f kg", res.currentWeight or 0, res.maxWeight or 100)
                end
            end
        end

        if deposited > 0 then
            StorageNetwork2.save()
        end
        if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
            if rejectedOverweight > 0 then
                SN2TerminalWindow.instance.statusMessage = getText(
                    "UI_SN2_DepositOverweight",
                    tostring(deposited),
                    tostring(rejectedOverweight),
                    lastWeightStr
                )
            elseif deposited > 0 then
                SN2TerminalWindow.instance.statusMessage = getText("UI_SN2_DepositDone", tostring(deposited))
            end
            SN2TerminalWindow.instance:refreshData()
        end
    end)
end

Events.OnGameStart.Add(onSN2GameStart)
Events.OnSave.Add(onSN2Save)
Events.OnFillWorldObjectContextMenu.Add(onSN2FillWorldContextMenu)
Events.OnFillInventoryObjectContextMenu.Add(onSN2FillInventoryContextMenu)
