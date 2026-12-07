-- StorageNetwork2 Dedicated Server & Co-op Host Authority Dispatcher
if not isServer or not isServer() then
    return
end

local serverInitialized = false
local serverWorkbenchJobs = {}
local serverWbTickHooked = false
local onSN2ServerWorkbenchTick

local function getServerSandboxBool(key, fallback)
    local sb = SandboxVars and SandboxVars.StorageNetwork2
    if sb and sb[key] ~= nil then
        return sb[key] == true
    end
    return fallback
end

local function getServerSandboxNumber(key, fallback, minVal, maxVal)
    local sb = SandboxVars and SandboxVars.StorageNetwork2
    local v = sb and tonumber(sb[key])
    if v == nil then return fallback end
    if minVal ~= nil and v < minVal then v = minVal end
    if maxVal ~= nil and v > maxVal then v = maxVal end
    return v
end

local function calcDelegatedStepDurationSec(player, craftRecipe, workbenchCount)
    if not craftRecipe then return 0.5 end
    if player and player.isTimedActionInstant and player:isTimedActionInstant() then
        return 0.05
    end
    local maxBenches = math.floor(getServerSandboxNumber("MaxWorkbenches", 1, 1, 16) + 0.5)
    local perBenchPct = math.floor(getServerSandboxNumber("WorkbenchEfficiencyPercent", 50, 10, 500) + 0.5)
    local effBenches = math.min(maxBenches, math.max(0, math.floor(workbenchCount or 0)))
    local mult = (effBenches <= 0) and 1.0 or math.max(0.1, effBenches * (perBenchPct / 100.0))
    local baseTicks = craftRecipe:getTime(player) * 5
    local ticks = math.max(1, math.floor((baseTicks / mult) + 0.5))
    return math.max(0.15, ticks / 30.0)
end

local function buildServerManualInputsMap(player, recipeObj, realTbl, preferredTypes)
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
                if specific and specific > 0 then need = specific end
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

local function onSN2ServerStart()
    if serverInitialized then return end
    serverInitialized = true
    serverWorkbenchJobs = {}
    if serverWbTickHooked and Events.OnTick then
        Events.OnTick.Remove(onSN2ServerWorkbenchTick)
        serverWbTickHooked = false
    end
    if StorageNetwork2 then
        StorageNetwork2.ensureSpritesRegistered()
        StorageNetwork2.onGameStart()
    end
end

local function onSN2ServerSave()
    if StorageNetwork2 then
        StorageNetwork2.saveIfDirty()
    end
end

local function resolveTargetArg(args)
    if not args then return nil end
    if args.netId and args.netId ~= "" then
        return tostring(args.netId)
    end
    if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil and StorageNetwork2 then
        return StorageNetwork2.serverFindTerminalAt(math.floor(args.tx), math.floor(args.ty), math.floor(args.tz))
    end
    return nil
end

local function copyTable(src)
    local out = {}
    if src then
        for k, v in pairs(src) do
            out[k] = v
        end
    end
    return out
end

local function replyToPlayer(player, reqId, cmd, payload)
    if not player then return end
    local res = copyTable(payload)
    if reqId ~= nil then
        res.reqId = reqId
    end
    sendServerCommand(player, "SN2", cmd .. "Res", res)
end

local function broadcastVisualsAt(x, y, z)
    if not StorageNetwork2 or x == nil or y == nil or z == nil then return end
    local info = StorageNetwork2.serverRefreshNetworkAt(math.floor(x), math.floor(y), math.floor(z))
    if info and info.ok then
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

local function broadcastVaultChanged(netId, args)
    if not netId or netId == "" then return end
    sendServerCommand("SN2", "vaultChanged", {
        networkId = tostring(netId),
        tx = args and args.tx or nil,
        ty = args and args.ty or nil,
        tz = args and args.tz or nil,
    })
end

local function buildWbStatusPayload(netId, job, bannerKey, bannerA1, bannerA2)
    if not job then
        return {
            networkId = tostring(netId or ""),
            active = false,
            bannerKey = bannerKey,
            bannerA1 = bannerA1,
            bannerA2 = bannerA2,
        }
    end
    return {
        networkId = tostring(netId or ""),
        active = job.active == true,
        tx = job.tx,
        ty = job.ty,
        tz = job.tz,
        recipeName = job.recipeName,
        ownerUsername = job.ownerUsername,
        totalCount = job.totalCount,
        completedCount = job.completedCount,
        stepDurationMs = math.floor((job.stepDurationSec or 0.5) * 1000),
        bannerKey = bannerKey,
        bannerA1 = bannerA1,
        bannerA2 = bannerA2,
    }
end

local function stopServerWorkbenchJob(netId, bannerKey, bannerA1, bannerA2)
    local job = serverWorkbenchJobs[netId]
    serverWorkbenchJobs[netId] = nil
    if job then
        job.active = false
        if job.tx ~= nil and job.ty ~= nil and job.tz ~= nil then
            sendServerCommand("SN2", "workbenchAnim", {
                tx = job.tx,
                ty = job.ty,
                tz = job.tz,
                active = false,
                frame = 0,
            })
        end
    end
    sendServerCommand("SN2", "wbStatus", buildWbStatusPayload(netId, nil, bannerKey, bannerA1, bannerA2))
    local any = false
    for _ in pairs(serverWorkbenchJobs) do
        any = true
        break
    end
    if not any and serverWbTickHooked and Events.OnTick then
        Events.OnTick.Remove(onSN2ServerWorkbenchTick)
        serverWbTickHooked = false
    end
end

local function executeServerCraftStep(player, target, targetArgs, recipeName, preferredTypes, outputMode, wirelessItemId, grantXp)
    if not player or not target or not recipeName or recipeName == "" or not StorageNetwork2 then
        return { ok = false, reason = "INVALID" }
    end
    local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(recipeName)
    if not craftRecipe then
        return { ok = false, reason = "NO_RECIPE" }
    end

    local prep = StorageNetwork2.serverCraftPrepare(player, target, recipeName, preferredTypes, math.floor(wirelessItemId or -1), false)
    if not (prep and prep.ok) then
        return prep or { ok = false, reason = "MISSING_INPUTS" }
    end

    local postLuaTbl = StorageNetwork2.serverCollectNearbyContainersTable(player)
    local postList = ArrayList.new()
    for _, c in ipairs(postLuaTbl or {}) do
        postList:add(c)
    end
    local worldObj = (type(target) ~= "string") and target or nil
    local logic = HandcraftLogic.new(player, nil, worldObj)
    logic:setContainers(postList)
    logic:setRecipe(craftRecipe)
    if logic.refresh then
        logic:refresh()
    end

    local manualMap = buildServerManualInputsMap(player, craftRecipe, postLuaTbl, preferredTypes)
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

    local performed = StorageNetwork2.performHandcraftRecipe(logic, grantXp == true)
    if not performed then
        StorageNetwork2.serverCraftReturnTools(player, target, prep.borrowedItems, false)
        return { ok = false, reason = "HANDCRAFT_FAILED" }
    end

    local inv = player:getInventory()
    local created = ArrayList.new()
    logic:getCreatedOutputItems(created)
    for i = 0, created:size() - 1 do
        local outItem = created:get(i)
        if outItem then
            if outputMode == "TERMINAL" and inv then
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

    if outputMode == "TERMINAL" then
        for i = 0, created:size() - 1 do
            local outItem = created:get(i)
            if outItem then
                local dRes = StorageNetwork2.serverDepositSingleCraftOutput(player, target, outItem, math.floor(wirelessItemId or -1))
                if not (dRes and dRes.ok) then
                    if inv and inv:contains(outItem) then
                        if inv:getCapacityWeight() <= inv:getEffectiveCapacity(player) then
                            StorageNetwork2.serverSyncInventoryItemAdd(player, outItem)
                        else
                            inv:Remove(outItem)
                            Actions.addOrDropItem(player, outItem)
                        end
                    end
                end
            end
        end
    end

    StorageNetwork2.serverCraftReturnTools(player, target, prep.borrowedItems, false)
    StorageNetwork2.saveIfDirty()

    local vx = (prep.tx ~= nil) and prep.tx or (targetArgs and targetArgs.tx)
    local vy = (prep.ty ~= nil) and prep.ty or (targetArgs and targetArgs.ty)
    local vz = (prep.tz ~= nil) and prep.tz or (targetArgs and targetArgs.tz)
    broadcastVaultChanged(prep.networkId, { tx = vx, ty = vy, tz = vz })
    if vx ~= nil and vy ~= nil and vz ~= nil then
        broadcastVisualsAt(vx, vy, vz)
    end
    return { ok = true, networkId = prep.networkId }
end

onSN2ServerWorkbenchTick = function()
    if not StorageNetwork2 then return end
    local now = getTimestampMs()
    local ids = {}
    for netId, job in pairs(serverWorkbenchJobs) do
        if job and job.active then
            table.insert(ids, netId)
        end
    end

    for _, netId in ipairs(ids) do
        local job = serverWorkbenchJobs[netId]
        if job and job.active then
            local owner = StorageNetwork2.serverFindOnlinePlayerByUsername(job.ownerUsername)
            if not owner or (owner.isDead and owner:isDead()) or not owner:getInventory() then
                stopServerWorkbenchJob(netId, "UI_SN2_CraftStopped")
            else
                if (now - (job.lastAnimMs or 0)) >= 150 then
                    job.lastAnimMs = now
                    local st = StorageNetwork2.inspectTerminalState(netId)
                    if not st or not st.valid or st.conflict or not st.powered or st.hasWorkbench ~= true then
                        local bKey = (st and st.conflict) and "UI_SN2_CraftErr_CONFLICT"
                                or ((st and not st.powered) and "UI_SN2_CraftErr_NO_POWER" or "UI_SN2_CraftStopped")
                        stopServerWorkbenchJob(netId, bKey)
                    else
                        job.animFrame = ((job.animFrame or 0) % 3) + 1
                        if job.tx ~= nil and job.ty ~= nil and job.tz ~= nil then
                            sendServerCommand("SN2", "workbenchAnim", {
                                tx = job.tx,
                                ty = job.ty,
                                tz = job.tz,
                                active = true,
                                frame = job.animFrame,
                            })
                        end
                    end
                end

                if job.active and (now - (job.stepStartedMs or now)) >= math.floor((job.stepDurationSec or 0.5) * 1000) then
                    local craftTarget = netId
                    if job.tx ~= nil and job.ty ~= nil and job.tz ~= nil then
                        local termObj = StorageNetwork2.serverFindTerminalAt(math.floor(job.tx), math.floor(job.ty), math.floor(job.tz))
                        if termObj then craftTarget = termObj end
                    end
                    local stepRes = executeServerCraftStep(
                        owner,
                        craftTarget,
                        job,
                        job.recipeName,
                        job.preferredTypes,
                        "TERMINAL",
                        job.wirelessItemId or -1,
                        job.grantXp
                    )
                    if not (stepRes and stepRes.ok) then
                        local errKey = "UI_SN2_CraftErr_" .. tostring((stepRes and stepRes.reason) or "MISSING_INPUTS")
                        stopServerWorkbenchJob(netId, errKey)
                    else
                        job.completedCount = job.completedCount + 1
                        if job.completedCount < job.totalCount then
                            job.stepStartedMs = getTimestampMs()
                            local recipeObj = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(job.recipeName)
                            local st = StorageNetwork2.inspectTerminalState(craftTarget)
                            if recipeObj then
                                job.stepDurationSec = calcDelegatedStepDurationSec(owner, recipeObj, st and st.workbenchCount or 1)
                            end
                            sendServerCommand("SN2", "wbStatus", buildWbStatusPayload(
                                netId,
                                job,
                                "UI_SN2_CraftStageDelegate",
                                tostring(job.completedCount + 1),
                                tostring(job.totalCount)
                            ))
                        else
                            stopServerWorkbenchJob(
                                netId,
                                "UI_SN2_CraftDone",
                                tostring(job.completedCount),
                                tostring(job.totalCount)
                            )
                        end
                    end
                end
            end
        end
    end
end

local function onSN2ClientCommand(module, command, player, args)
    if module ~= "SN2" or not StorageNetwork2 then
        return
    end
    if not serverInitialized then
        onSN2ServerStart()
    end
    args = args or {}
    local reqId = args.reqId

    if command == "query" then
        local target = resolveTargetArg(args)
        if target and not StorageNetwork2.canPlayerOperateTarget(target, player) then
            replyToPlayer(player, reqId, "query", { valid = false, reason = "NOT_MEMBER", items = {}, categories = {} })
            return
        end
        local qr = target and StorageNetwork2.query(
            target,
            tostring(args.zone or "NORMAL"),
            tostring(args.search or ""),
            tostring(args.category or "ALL"),
            tostring(args.sort or "COUNT"),
            args.asc ~= false,
            math.floor(args.offset or 0),
            math.floor(args.limit or 14)
        ) or { valid = false, items = {}, categories = {} }
        replyToPlayer(player, reqId, "query", qr)
        return
    end

    if command == "inspect" then
        local target = resolveTargetArg(args)
        if target and not StorageNetwork2.canPlayerOperateTarget(target, player) then
            replyToPlayer(player, reqId, "inspect", { valid = false, reason = "NOT_MEMBER" })
            return
        end
        local st = target and StorageNetwork2.inspectTerminalState(target) or { valid = false }
        replyToPlayer(player, reqId, "inspect", st)
        return
    end

    if command == "status" then
        local target = resolveTargetArg(args)
        if target and not StorageNetwork2.canPlayerOperateTarget(target, player) then
            replyToPlayer(player, reqId, "status", { valid = false, reason = "NOT_MEMBER" })
            return
        end
        local st = target and StorageNetwork2.getNetworkStatus(target) or { valid = false }
        replyToPlayer(player, reqId, "status", st)
        return
    end

    if command == "deposit" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "deposit", { ok = false, reason = "NOT_FOUND" })
            return
        end
        local res = StorageNetwork2.serverDepositByItemId(
            player,
            target,
            tostring(args.zone or "NORMAL"),
            math.floor(args.itemId or -1),
            math.floor(args.contX or 0),
            math.floor(args.contY or 0),
            math.floor(args.contZ or 0),
            math.floor(args.contObjIdx or -1),
            math.floor(args.contIdx or 0),
            math.floor(args.wirelessItemId or -1)
        )
        replyToPlayer(player, reqId, "deposit", res)
        if res and res.ok then
            broadcastVaultChanged(res.networkId, args)
            if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
                broadcastVisualsAt(args.tx, args.ty, args.tz)
            end
        end
        return
    end

    if command == "withdraw" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "withdraw", { withdrawn = 0, remaining = 0, blockedReason = "NOT_FOUND" })
            return
        end
        local res = StorageNetwork2.serverWithdrawToPlayer(
            player,
            target,
            tostring(args.zone or "NORMAL"),
            tostring(args.bucketKey or ""),
            math.floor(args.count or 0),
            math.floor(args.wirelessItemId or -1)
        )
        replyToPlayer(player, reqId, "withdraw", res)
        if res and (res.withdrawn or 0) > 0 then
            broadcastVaultChanged(res.networkId, args)
            if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
                broadcastVisualsAt(args.tx, args.ty, args.tz)
            end
        end
        return
    end

    if command == "delete" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "delete", { deleted = 0, remaining = 0 })
            return
        end
        local res = StorageNetwork2.serverDeleteItems(
            player,
            target,
            tostring(args.zone or "NORMAL"),
            tostring(args.bucketKey or ""),
            math.floor(args.count or 99999999)
        )
        replyToPlayer(player, reqId, "delete", res)
        if res and (res.deleted or 0) > 0 then
            broadcastVaultChanged(res.networkId, args)
            if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
                broadcastVisualsAt(args.tx, args.ty, args.tz)
            end
        end
        return
    end

    if command == "installBattery" then
        local res = StorageNetwork2.serverInstallBattery(
            player,
            math.floor(args.tx or 0),
            math.floor(args.ty or 0),
            math.floor(args.tz or 0),
            math.floor(args.batteryItemId or -1)
        )
        replyToPlayer(player, reqId, "installBattery", res)
        if res and res.ok then
            broadcastVisualsAt(args.tx, args.ty, args.tz)
        end
        return
    end

    if command == "removeBattery" then
        local res = StorageNetwork2.serverRemoveBattery(
            player,
            math.floor(args.tx or 0),
            math.floor(args.ty or 0),
            math.floor(args.tz or 0)
        )
        replyToPlayer(player, reqId, "removeBattery", res)
        if res and res.ok then
            broadcastVisualsAt(args.tx, args.ty, args.tz)
        end
        return
    end

    if command == "bindWireless" then
        local res = StorageNetwork2.serverBindWireless(
            player,
            math.floor(args.tx or 0),
            math.floor(args.ty or 0),
            math.floor(args.tz or 0),
            math.floor(args.wirelessItemId or -1)
        )
        replyToPlayer(player, reqId, "bindWireless", res)
        return
    end

    if command == "refreshNet" then
        broadcastVisualsAt(args.x, args.y, args.z)
        return
    end

    if command == "pulseLights" then
        sendServerCommand("SN2", "pulseLights", {
            tx = args.tx,
            ty = args.ty,
            tz = args.tz,
            active = args.active == true,
            zone = tostring(args.zone or "NORMAL"),
            includeWireless = args.includeWireless == true,
        })
        return
    end

    if command == "workbenchAnim" then
        sendServerCommand("SN2", "workbenchAnim", {
            tx = args.tx,
            ty = args.ty,
            tz = args.tz,
            active = args.active == true,
            frame = math.floor(args.frame or 0),
        })
        return
    end

    if command == "claimTerminal" then
        if args.tx ~= nil and args.ty ~= nil and args.tz ~= nil then
            local termObj = StorageNetwork2.serverFindTerminalAt(math.floor(args.tx), math.floor(args.ty), math.floor(args.tz))
            if termObj then
                StorageNetwork2.registerTerminalCreator(termObj, player)
                broadcastVisualsAt(args.tx, args.ty, args.tz)
            end
        end
        return
    end

    if command == "syncMyTraits" then
        local sRes = StorageNetwork2.syncPlayerTraits(player)
        if sRes and sRes.changed and sRes.networks then
            for i = 1, #sRes.networks do
                local n = sRes.networks[i]
                if n and n.networkId then
                    broadcastVaultChanged(n.networkId, n)
                    if n.tx ~= nil and n.ty ~= nil and n.tz ~= nil then
                        broadcastVisualsAt(n.tx, n.ty, n.tz)
                    end
                end
            end
        end
        return
    end

    if command == "getMembers" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.getMemberInfo(target, player) or { ok = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "getMembers", res)
        return
    end

    if command == "inviteMember" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.inviteMember(target, player, tostring(args.targetUsername or "")) or { ok = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "inviteMember", res)
        if res and res.ok then
            local targetPlayer = StorageNetwork2.serverFindOnlinePlayerByUsername(res.targetUsername)
            if targetPlayer then
                sendServerCommand(targetPlayer, "SN2", "memberInvite", {
                    networkId = res.networkId,
                    inviterName = res.inviterName,
                    tx = args.tx,
                    ty = args.ty,
                    tz = args.tz,
                })
            end
        end
        return
    end

    if command == "respondInvite" then
        local res = StorageNetwork2.respondMemberInvite(player, tostring(args.networkId or ""), args.accept == true)
        replyToPlayer(player, reqId, "respondInvite", res)
        if res and res.ok and res.accepted then
            local vx = res.tx or args.tx
            local vy = res.ty or args.ty
            local vz = res.tz or args.tz
            broadcastVaultChanged(res.networkId, { tx = vx, ty = vy, tz = vz })
            if vx ~= nil and vy ~= nil and vz ~= nil then
                broadcastVisualsAt(vx, vy, vz)
            end
        end
        return
    end

    if command == "kickMember" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.kickMember(target, player, tostring(args.targetUsername or "")) or { ok = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "kickMember", res)
        if res and res.ok then
            local vx = res.tx or args.tx
            local vy = res.ty or args.ty
            local vz = res.tz or args.tz
            broadcastVaultChanged(res.networkId, { tx = vx, ty = vy, tz = vz })
            if vx ~= nil and vy ~= nil and vz ~= nil then
                broadcastVisualsAt(vx, vy, vz)
            end
            local kickedPlayer = StorageNetwork2.serverFindOnlinePlayerByUsername(res.targetUsername)
            if kickedPlayer then
                sendServerCommand(kickedPlayer, "SN2", "memberKicked", { networkId = res.networkId })
            end
        end
        return
    end

    if command == "leaveNetwork" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.leaveNetwork(target, player) or { ok = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "leaveNetwork", res)
        if res and res.ok then
            local vx = res.tx or args.tx
            local vy = res.ty or args.ty
            local vz = res.tz or args.tz
            broadcastVaultChanged(res.networkId, { tx = vx, ty = vy, tz = vz })
            if vx ~= nil and vy ~= nil and vz ~= nil then
                broadcastVisualsAt(vx, vy, vz)
            end
        end
        return
    end

    if command == "transferAdmin" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.transferAdmin(target, player, tostring(args.targetUsername or "")) or { ok = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "transferAdmin", res)
        if res and res.ok then
            broadcastVaultChanged(res.networkId, args)
        end
        return
    end

    if command == "craftQuery" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.serverQueryCraftRecipes(
            player,
            target,
            tostring(args.search or ""),
            tostring(args.category or "ALL"),
            args.onlyCraftable == true
        ) or { ok = false, reason = "NOT_FOUND", recipes = {}, categories = {} }
        if res and res.ok and res.networkId and serverWorkbenchJobs[res.networkId] then
            res.activeJob = buildWbStatusPayload(res.networkId, serverWorkbenchJobs[res.networkId])
        end
        replyToPlayer(player, reqId, "craftQuery", res)
        return
    end

    if command == "craftDetail" then
        local target = resolveTargetArg(args)
        local res = target and StorageNetwork2.serverGetCraftRecipeDetail(
            player,
            target,
            tostring(args.recipeName or ""),
            args.preferredTypes
        ) or { ok = false, found = false, reason = "NOT_FOUND" }
        replyToPlayer(player, reqId, "craftDetail", res)
        return
    end

    if command == "craftExecuteStep" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "craftExecuteStep", { ok = false, reason = "NOT_FOUND" })
            return
        end
        local res = executeServerCraftStep(
            player,
            target,
            args,
            tostring(args.recipeName or ""),
            args.preferredTypes,
            tostring(args.outputMode or "TERMINAL"),
            math.floor(args.wirelessItemId or -1),
            args.grantXp ~= false
        )
        replyToPlayer(player, reqId, "craftExecuteStep", res)
        return
    end

    if command == "wbStart" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NOT_FOUND" })
            return
        end
        if not StorageNetwork2.canPlayerOperateTarget(target, player) then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NOT_MEMBER" })
            return
        end
        local st = StorageNetwork2.inspectTerminalState(target)
        if not st or not st.valid then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NOT_FOUND" })
            return
        end
        if st.conflict then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "CONFLICT" })
            return
        end
        if not st.powered then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NO_POWER" })
            return
        end
        if (args.wirelessItemId ~= nil or type(target) == "string") and not st.hasWirelessStation then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NO_POWER" })
            return
        end
        if st.hasWorkbench ~= true then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NO_WORKBENCH" })
            return
        end

        local netId = tostring(st.networkId or "")
        if netId == "" then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NOT_FOUND" })
            return
        end
        if serverWorkbenchJobs[netId] and serverWorkbenchJobs[netId].active then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "WORKBENCH_BUSY" })
            return
        end

        local recipeName = tostring(args.recipeName or "")
        local craftRecipe = ScriptManager and ScriptManager.instance and ScriptManager.instance:getCraftRecipe(recipeName)
        if not craftRecipe then
            replyToPlayer(player, reqId, "wbStart", { ok = false, reason = "NO_RECIPE" })
            return
        end

        local ownerKey = (player and player.getUsername and player:getUsername()) or ""
        local jx, jy, jz = args.tx, args.ty, args.tz
        if type(target) ~= "string" and target.getSquare then
            local sq = target:getSquare()
            if sq then
                jx, jy, jz = sq:getX(), sq:getY(), sq:getZ()
            end
        end

        local job = {
            active = true,
            networkId = netId,
            ownerUsername = ownerKey,
            recipeName = recipeName,
            preferredTypes = args.preferredTypes,
            totalCount = math.max(1, math.floor(args.totalCount or 1)),
            completedCount = 0,
            grantXp = getServerSandboxBool("DelegatedGrantXp", false),
            wirelessItemId = args.wirelessItemId and math.floor(args.wirelessItemId) or -1,
            tx = jx,
            ty = jy,
            tz = jz,
            stepStartedMs = getTimestampMs(),
            stepDurationSec = calcDelegatedStepDurationSec(player, craftRecipe, st.workbenchCount or 1),
            lastAnimMs = getTimestampMs(),
            animFrame = 1,
        }
        serverWorkbenchJobs[netId] = job
        if not serverWbTickHooked and Events.OnTick then
            Events.OnTick.Add(onSN2ServerWorkbenchTick)
            serverWbTickHooked = true
        end
        if jx ~= nil and jy ~= nil and jz ~= nil then
            sendServerCommand("SN2", "workbenchAnim", { tx = jx, ty = jy, tz = jz, active = true, frame = 1 })
        end
        local statusPayload = buildWbStatusPayload(netId, job, "UI_SN2_CraftStageDelegate", "1", tostring(job.totalCount))
        sendServerCommand("SN2", "wbStatus", statusPayload)
        replyToPlayer(player, reqId, "wbStart", { ok = true, job = statusPayload })
        return
    end

    if command == "wbStop" then
        local target = resolveTargetArg(args)
        if not target then
            replyToPlayer(player, reqId, "wbStop", { ok = false, reason = "NOT_FOUND" })
            return
        end
        if not StorageNetwork2.canPlayerOperateTarget(target, player) then
            replyToPlayer(player, reqId, "wbStop", { ok = false, reason = "NOT_MEMBER" })
            return
        end
        local st = StorageNetwork2.inspectTerminalState(target)
        local netId = st and tostring(st.networkId or "") or tostring(args.netId or "")
        if netId ~= "" and serverWorkbenchJobs[netId] then
            stopServerWorkbenchJob(netId, "UI_SN2_CraftStopped")
        end
        replyToPlayer(player, reqId, "wbStop", { ok = true, networkId = netId })
        return
    end

    if command == "wbQuery" then
        local target = resolveTargetArg(args)
        local st = target and StorageNetwork2.inspectTerminalState(target) or nil
        local netId = st and tostring(st.networkId or "") or tostring(args.netId or "")
        local job = (netId ~= "") and serverWorkbenchJobs[netId] or nil
        replyToPlayer(player, reqId, "wbQuery", buildWbStatusPayload(netId, job))
        return
    end
end

if Events.OnServerStarted then
    Events.OnServerStarted.Add(onSN2ServerStart)
end
if Events.OnGameTimeLoaded then
    Events.OnGameTimeLoaded.Add(onSN2ServerStart)
end
if Events.OnServerStartSaving then
    Events.OnServerStartSaving.Add(onSN2ServerSave)
end
if Events.OnSave then
    Events.OnSave.Add(onSN2ServerSave)
end
if Events.OnClientCommand then
    Events.OnClientCommand.Add(onSN2ClientCommand)
end
