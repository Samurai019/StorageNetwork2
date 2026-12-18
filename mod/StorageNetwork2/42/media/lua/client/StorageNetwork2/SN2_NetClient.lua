-- StorageNetwork2 Multiplayer Client RPC & Visual Sync Router

SN2Net = SN2Net or {}
SN2Net._nextReqId = SN2Net._nextReqId or 1
SN2Net._pending = SN2Net._pending or {}

function SN2Net.isMPClient()
    if StorageNetwork2 and StorageNetwork2.isMultiplayerClient then
        return StorageNetwork2.isMultiplayerClient() == true
    end
    return (isClient and isClient() == true) or false
end

function SN2Net.resetAll()
    SN2Net._pending = {}
    SN2Net._nextReqId = 1
end

function SN2Net.buildTargetArgs(terminalTarget, wirelessItem)
    local args = {}
    if type(terminalTarget) == "string" then
        args.netId = terminalTarget
        if wirelessItem and wirelessItem.getID then
            args.wirelessItemId = wirelessItem:getID()
        elseif wirelessItem and wirelessItem.getModData then
            local md = wirelessItem:getModData()
            if md and md.sn2BoundX ~= nil and md.sn2BoundY ~= nil and md.sn2BoundZ ~= nil then
                args.tx = md.sn2BoundX
                args.ty = md.sn2BoundY
                args.tz = md.sn2BoundZ
            end
        end
    elseif terminalTarget and terminalTarget.getSquare then
        local sq = terminalTarget:getSquare()
        if sq then
            args.tx = sq:getX()
            args.ty = sq:getY()
            args.tz = sq:getZ()
        end
        if terminalTarget.getModData then
            local md = terminalTarget:getModData()
            if md and md.sn2NetworkId and md.sn2NetworkId ~= "" then
                args.netId = tostring(md.sn2NetworkId)
            end
        end
    end
    return args
end

function SN2Net.findContainerDescriptor(container, player)
    local out = { contX = 0, contY = 0, contZ = 0, contObjIdx = -1, contIdx = 0 }
    if not container then
        return out
    end
    if player and player.getInventory then
        local inv = player:getInventory()
        if container == inv or (container.isInCharacterInventory and container:isInCharacterInventory(player)) then
            return out
        end
    end
    local parent = container.getParent and container:getParent()
    local sq = parent and parent.getSquare and parent:getSquare()
    if sq then
        out.contX = sq:getX()
        out.contY = sq:getY()
        out.contZ = sq:getZ()
        local objs = sq:getObjects()
        if objs then
            for i = 0, objs:size() - 1 do
                if objs:get(i) == parent then
                    out.contObjIdx = i
                    if parent.getContainerCount then
                        local n = parent:getContainerCount()
                        for ci = 0, n - 1 do
                            if parent:getContainerByIndex(ci) == container then
                                out.contIdx = ci
                                break
                            end
                        end
                    end
                    break
                end
            end
        end
    end
    return out
end

local function getActiveCommandPlayer()
    if getSpecificPlayer then
        return getSpecificPlayer(0) or getPlayer()
    end
    return getPlayer and getPlayer() or nil
end

function SN2Net.request(cmd, args, callback)
    local player = getActiveCommandPlayer()
    if not player then
        if callback then callback(nil) end
        return nil
    end
    local now = getTimestampMs and getTimestampMs() or 0
    for k, entry in pairs(SN2Net._pending) do
        if now > 0 and (now - (entry.ts or 0)) > 15000 then
            SN2Net._pending[k] = nil
        end
    end

    local reqId = SN2Net._nextReqId
    SN2Net._nextReqId = reqId + 1
    local payload = {}
    if args then
        for k, v in pairs(args) do
            payload[k] = v
        end
    end
    payload.reqId = reqId
    if callback then
        SN2Net._pending[reqId] = { cb = callback, ts = now }
    end
    sendClientCommand(player, "SN2", cmd, payload)
    return reqId
end

function SN2Net.notify(cmd, args)
    local player = getActiveCommandPlayer()
    if not player then return end
    sendClientCommand(player, "SN2", cmd, args or {})
end

local function doesWindowMatchNetwork(win, networkId, tx, ty, tz)
    if not win or not win:getIsVisible() then return false end
    if type(win.terminalObj) == "string" and networkId and win.terminalObj == networkId then
        return true
    end
    if win.terminalObj and win.terminalObj.getModData then
        local md = win.terminalObj:getModData()
        if md and md.sn2NetworkId and md.sn2NetworkId == networkId then
            return true
        end
        if win.terminalObj.getSquare and tx ~= nil and ty ~= nil and tz ~= nil then
            local sq = win.terminalObj:getSquare()
            if sq and sq:getX() == tx and sq:getY() == ty and sq:getZ() == tz then
                return true
            end
        end
    end
    return false
end

local function onSN2ServerCommand(module, command, args)
    if module ~= "SN2" then return end
    args = args or {}

    if args.reqId ~= nil then
        local entry = SN2Net._pending[args.reqId]
        if entry then
            SN2Net._pending[args.reqId] = nil
            if entry.cb then
                entry.cb(args)
            end
        end
        return
    end

    if command == "netVisuals" and StorageNetwork2 then
        if args.x ~= nil and args.y ~= nil and args.z ~= nil then
            local vx, vy, vz = math.floor(args.x), math.floor(args.y), math.floor(args.z)
            local mode = tostring(args.lightMode or "OFF")
            local wbPow = (args.wbPowered == true)
            local cell = getCell and getCell()
            local sq = cell and cell:getGridSquare(vx, vy, vz) or nil
            if sq and StorageNetwork2.syncClientVisualsAtSquare then
                StorageNetwork2.syncClientVisualsAtSquare(sq, mode, wbPow)
            end
            -- Re-apply once ~250ms later in case transmitCompleteItemToClients()
            -- for a newly built/placed object arrives a few frames after netVisuals.
            SN2Net._pendingVisuals = SN2Net._pendingVisuals or {}
            local dueMs = (getTimestampMs and getTimestampMs() or 0) + 250
            table.insert(SN2Net._pendingVisuals, { x = vx, y = vy, z = vz, mode = mode, wbPow = wbPow, due = dueMs })
            if not SN2Net._visualTickHooked and Events.OnTick then
                SN2Net._visualTickHooked = true
                SN2Net._onVisualRetryTick = function()
                    local q = SN2Net._pendingVisuals
                    if not q or #q == 0 then
                        Events.OnTick.Remove(SN2Net._onVisualRetryTick)
                        SN2Net._visualTickHooked = false
                        return
                    end
                    local now = getTimestampMs and getTimestampMs() or 0
                    local c = getCell and getCell()
                    local i = 1
                    while i <= #q do
                        local item = q[i]
                        if now >= item.due then
                            local s = c and c:getGridSquare(item.x, item.y, item.z) or nil
                            if s and StorageNetwork2 and StorageNetwork2.syncClientVisualsAtSquare then
                                StorageNetwork2.syncClientVisualsAtSquare(s, item.mode, item.wbPow)
                            end
                            table.remove(q, i)
                        else
                            i = i + 1
                        end
                    end
                    if #q == 0 then
                        Events.OnTick.Remove(SN2Net._onVisualRetryTick)
                        SN2Net._visualTickHooked = false
                    end
                end
                Events.OnTick.Add(SN2Net._onVisualRetryTick)
            end
        end
        return
    end

    if command == "vaultChanged" then
        local win = SN2TerminalWindow and SN2TerminalWindow.instance
        if doesWindowMatchNetwork(win, args.networkId, args.tx, args.ty, args.tz) and win.refreshData then
            win:refreshData()
        end
        local mWin = SN2MembersWindow and SN2MembersWindow.instance
        if doesWindowMatchNetwork(mWin, args.networkId, args.tx, args.ty, args.tz) and mWin.refreshMembers then
            mWin:refreshMembers()
        end
        if SN2CraftWindow and SN2CraftWindow.markInstanceDirty then
            SN2CraftWindow.markInstanceDirty()
        end
        return
    end

    if command == "wbStatus" then
        if SN2WorkbenchJobManager and SN2WorkbenchJobManager.onServerJobStatus then
            SN2WorkbenchJobManager.onServerJobStatus(args)
        end
        return
    end

    if command == "memberInvite" then
        if SN2MemberInviteModal and SN2MemberInviteModal.show then
            SN2MemberInviteModal.show(args.networkId, args.inviterName, args.tx, args.ty, args.tz)
        end
        return
    end

    if command == "memberKicked" then
        local p = getActiveCommandPlayer()
        local kickedMatched = false
        for _, winRef in ipairs({
            SN2TerminalWindow and SN2TerminalWindow.instance,
            SN2UpgradeWindow and SN2UpgradeWindow.instance,
            SN2MembersWindow and SN2MembersWindow.instance,
            SN2CraftWindow and SN2CraftWindow.instance,
        }) do
            if doesWindowMatchNetwork(winRef, args.networkId, nil, nil, nil) then
                winRef:close()
                kickedMatched = true
            end
        end
        if kickedMatched and p and p.Say then
            p:Say(getText("UI_SN2_NotMember"))
        end
        return
    end

    if command == "pulseLights" and StorageNetwork2 then
        if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
            local termObj = StorageNetwork2.serverFindTerminalAt(math.floor(args.tx), math.floor(args.ty), math.floor(args.tz))
            if termObj then
                StorageNetwork2.pulseNetworkTransferLights(
                    termObj,
                    args.active == true,
                    tostring(args.zone or "NORMAL"),
                    args.includeWireless == true
                )
            end
        end
        return
    end

    if command == "workbenchAnim" and StorageNetwork2 then
        if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
            local termObj = StorageNetwork2.serverFindTerminalAt(math.floor(args.tx), math.floor(args.ty), math.floor(args.tz))
            if termObj then
                StorageNetwork2.setWorkbenchWorkingAnimation(termObj, args.active == true, math.floor(args.frame or 0))
            end
        end
        return
    end
end

if Events.OnServerCommand then
    Events.OnServerCommand.Add(onSN2ServerCommand)
end
