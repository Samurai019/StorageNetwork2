require "StorageNetwork2/SN2_TerminalUI"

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

local function onSN2KeyPressed(key)
    if key == Keyboard.KEY_F8 then
        local player = getSpecificPlayer(0)
        if player and not player:isDead() then
            SN2TerminalWindow.openOrToggle(0)
        end
    end
end

local function onSN2FillWorldContextMenu(playerNum, context, worldobjects, test)
    if test then return end
    context:addOption(getText("UI_SN2_CtxOpenTerminal"), playerNum, function(pNum)
        SN2TerminalWindow.openOrToggle(pNum)
    end)
end

local function onSN2FillInventoryContextMenu(playerNum, context, items)
    if not StorageNetwork2 then return end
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
        for _, it in ipairs(list) do
            local container = it:getContainer()
            if container and StorageNetwork2.depositItem(player, container, it) then
                deposited = deposited + 1
            end
        end
        if deposited > 0 then
            StorageNetwork2.save()
            if SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                SN2TerminalWindow.instance:refreshData()
            end
        end
    end)
end

Events.OnGameStart.Add(onSN2GameStart)
Events.OnSave.Add(onSN2Save)
Events.OnKeyPressed.Add(onSN2KeyPressed)
Events.OnFillWorldObjectContextMenu.Add(onSN2FillWorldContextMenu)
Events.OnFillInventoryObjectContextMenu.Add(onSN2FillInventoryContextMenu)
