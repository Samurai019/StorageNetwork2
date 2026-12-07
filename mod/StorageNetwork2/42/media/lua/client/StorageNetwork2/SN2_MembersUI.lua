require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"
require "ISUI/ISButton"
require "StorageNetwork2/SN2_NetClient"
require "StorageNetwork2/SN2_UIState"

SN2MembersWindow = ISCollapsableWindow:derive("SN2MembersWindow")
SN2MembersWindow.instance = nil

SN2MemberInviteModal = ISCollapsableWindow:derive("SN2MemberInviteModal")
SN2MemberInviteModal.instance = nil

local function mText(key, a1, a2, a3)
    if a3 ~= nil then
        return getText(key, tostring(a1), tostring(a2), tostring(a3))
    elseif a2 ~= nil then
        return getText(key, tostring(a1), tostring(a2))
    elseif a1 ~= nil then
        return getText(key, tostring(a1))
    else
        return getText(key)
    end
end

local function measureW(text)
    return getTextManager():MeasureStringX(UIFont.Small, tostring(text or ""))
end

local function formatTraitInfo(traitState)
    local t = math.floor(tonumber(traitState) or 0)
    if t > 0 then
        return mText("UI_SN2_TraitOrganized"), 0.42, 0.96, 0.56
    elseif t < 0 then
        return mText("UI_SN2_TraitDisorganized"), 0.98, 0.52, 0.44
    end
    return mText("UI_SN2_TraitNormal"), 0.72, 0.76, 0.82
end

local function formatBonusPct(mult)
    local m = tonumber(mult) or 1.0
    local pct = math.floor((m - 1.0) * 100 + (m >= 1.0 and 0.5 or -0.5))
    if pct > 0 then
        return "+" .. tostring(pct) .. "%", 0.42, 0.96, 0.56
    elseif pct < 0 then
        return tostring(pct) .. "%", 0.98, 0.52, 0.44
    end
    return "0%", 0.78, 0.82, 0.88
end

local function resolveErrorText(reason)
    local r = tostring(reason or "")
    if r == "NOT_MEMBER" then return mText("UI_SN2_NotMember")
    elseif r == "NOT_ADMIN" then return mText("UI_SN2_ErrNotAdmin")
    elseif r == "PLAYER_OFFLINE" then return mText("UI_SN2_ErrPlayerOffline")
    elseif r == "ALREADY_MEMBER" then return mText("UI_SN2_ErrAlreadyMember")
    elseif r == "ADMIN_MUST_TRANSFER" then return mText("UI_SN2_ErrAdminMustTransfer")
    elseif r == "INVITE_EXPIRED" then return mText("UI_SN2_ErrInviteExpired")
    end
    return mText("UI_SN2_ErrActionFailed", r)
end

-- ============================================================================
-- Scrollable Row List Panel (with dynamically positioned row buttons)
-- ============================================================================
local SN2MemberListPanel = ISPanel:derive("SN2MemberListPanel")

function SN2MemberListPanel:new(x, y, w, h, owner, mode)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.owner = owner
    o.mode = mode -- "members" or "candidates"
    o.backgroundColor = { r = 0.08, g = 0.10, b = 0.13, a = 0.96 }
    o.borderColor = { r = 0.28, g = 0.45, b = 0.62, a = 0.85 }
    o.scrollOffset = 0
    o.rows = {}
    o.rowWidgets = {}
    o.emptyText = ""
    return o
end

function SN2MemberListPanel:setData(rows, emptyText)
    self.rows = rows or {}
    self.emptyText = emptyText or ""
    self:rebuildRowWidgets()
end

function SN2MemberListPanel:clearRowWidgets()
    for _, w in ipairs(self.rowWidgets) do
        self:removeChild(w)
    end
    self.rowWidgets = {}
end

function SN2MemberListPanel:rebuildRowWidgets()
    self:clearRowWidgets()
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = math.max(26, fontH + 10)
    local maxVisible = math.max(1, math.floor((self.height - 8) / rowH))
    local maxScroll = math.max(0, #self.rows - maxVisible)
    self.scrollOffset = math.max(0, math.min(self.scrollOffset, maxScroll))

    local y = 4
    for i = self.scrollOffset + 1, math.min(#self.rows, self.scrollOffset + maxVisible) do
        local rec = self.rows[i]
        local btnH = rowH - 6
        local rightX = self.width - 8
        if self.mode == "members" and self.owner and self.owner.isAdmin and not rec.isAdmin then
            local kickLbl = mText("UI_SN2_MemberKickBtn")
            local kickW = math.max(54, measureW(kickLbl) + 14)
            rightX = rightX - kickW
            local kickBtn = ISButton:new(rightX, y + 3, kickW, btnH, kickLbl, self.owner, function(win)
                win:onKickMember(rec.username)
            end)
            kickBtn:initialise()
            self:addChild(kickBtn)
            table.insert(self.rowWidgets, kickBtn)

            local trLbl = mText("UI_SN2_MemberTransferBtn")
            local trW = math.max(76, measureW(trLbl) + 14)
            rightX = rightX - 6 - trW
            local trBtn = ISButton:new(rightX, y + 3, trW, btnH, trLbl, self.owner, function(win)
                win:onTransferAdmin(rec.username)
            end)
            trBtn:initialise()
            self:addChild(trBtn)
            table.insert(self.rowWidgets, trBtn)
        elseif self.mode == "candidates" and self.owner and self.owner.isAdmin then
            local invLbl = mText("UI_SN2_MemberInviteBtn")
            local invW = math.max(58, measureW(invLbl) + 14)
            rightX = rightX - invW
            local invBtn = ISButton:new(rightX, y + 3, invW, btnH, invLbl, self.owner, function(win)
                win:onInviteCandidate(rec.username, rec.displayName)
            end)
            invBtn:initialise()
            self:addChild(invBtn)
            table.insert(self.rowWidgets, invBtn)
        end
        y = y + rowH
    end
end

function SN2MemberListPanel:prerender()
    ISPanel.prerender(self)
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = math.max(26, fontH + 10)
    local maxVisible = math.max(1, math.floor((self.height - 8) / rowH))

    self:setStencilRect(2, 2, math.max(10, self.width - 4), math.max(10, self.height - 4))
    if #self.rows == 0 then
        self:drawText(self.emptyText or "", 10, 8, 0.68, 0.72, 0.78, 1.0, UIFont.Small)
        self:clearStencilRect()
        return
    end

    local y = 4
    local textOffsetY = math.floor((rowH - fontH) / 2)
    for i = self.scrollOffset + 1, math.min(#self.rows, self.scrollOffset + maxVisible) do
        local rec = self.rows[i]
        if i % 2 == 0 then
            self:drawRect(2, y, self.width - 4, rowH - 1, 0.25, 0.16, 0.22, 0.30)
        end
        local nameStr = tostring(rec.displayName or rec.username or "")
        if rec.isAdmin then
            nameStr = "[" .. mText("UI_SN2_MemberAdminTag") .. "] " .. nameStr
        end
        local nr, ng, nb = rec.isAdmin and 1.0 or 0.90, rec.isAdmin and 0.88 or 0.94, rec.isAdmin and 0.42 or 0.98
        self:drawText(nameStr, 10, y + textOffsetY, nr, ng, nb, 1.0, UIFont.Small)

        local traitStr, tr, tg, tb = formatTraitInfo(rec.traitState)
        local traitX = 10 + measureW(nameStr) + 12
        self:drawText(traitStr, traitX, y + textOffsetY, tr, tg, tb, 1.0, UIFont.Small)

        y = y + rowH
    end
    self:clearStencilRect()
end

function SN2MemberListPanel:onMouseWheel(del)
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local rowH = math.max(26, fontH + 10)
    local maxVisible = math.max(1, math.floor((self.height - 8) / rowH))
    local maxScroll = math.max(0, #self.rows - maxVisible)
    local prev = self.scrollOffset
    if del > 0 then
        self.scrollOffset = math.min(maxScroll, self.scrollOffset + 1)
    elseif del < 0 then
        self.scrollOffset = math.max(0, self.scrollOffset - 1)
    end
    if self.scrollOffset ~= prev then
        self:rebuildRowWidgets()
    end
    return true
end

-- ============================================================================
-- Main Members Window
-- ============================================================================
function SN2MembersWindow:new(x, y, width, height, playerNum, terminalObj, wirelessItem)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = mText("UI_SN2_MembersTitle")
    o.playerNum = playerNum or 0
    o.terminalObj = terminalObj
    o.wirelessItem = wirelessItem
    o.resizable = true
    o.minimumWidth = 460
    o.minimumHeight = 380
    o.isAdmin = false
    o.isSinglePlayer = false
    o.networkId = ""
    o.adminUsername = ""
    o.adminDisplayName = ""
    o.capacityMultiplier = 1.0
    o.memberCount = 0
    o.statusText = ""
    return o
end

function SN2MembersWindow:createChildren()
    ISCollapsableWindow.createChildren(self)
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local btnH = math.max(24, fontH + 8)

    self.membersPanel = SN2MemberListPanel:new(16, 100, self.width - 32, 130, self, "members")
    self.membersPanel:initialise()
    self:addChild(self.membersPanel)

    self.candPanel = SN2MemberListPanel:new(16, 260, self.width - 32, 90, self, "candidates")
    self.candPanel:initialise()
    self:addChild(self.candPanel)

    local closeLbl = mText("UI_SN2_CloseBtn")
    local closeW = math.max(66, measureW(closeLbl) + 18)
    self.closeBtn = ISButton:new(self.width - 16 - closeW, 380, closeW, btnH, closeLbl, self, SN2MembersWindow.close)
    self.closeBtn:initialise()
    self:addChild(self.closeBtn)

    local refLbl = mText("UI_SN2_Refresh")
    local refW = math.max(66, measureW(refLbl) + 18)
    self.refreshBtn = ISButton:new(self.closeBtn:getX() - 8 - refW, 380, refW, btnH, refLbl, self, SN2MembersWindow.onClickRefresh)
    self.refreshBtn:initialise()
    self:addChild(self.refreshBtn)

    local leaveLbl = mText("UI_SN2_MemberLeaveBtn")
    local leaveW = math.max(82, measureW(leaveLbl) + 18)
    self.leaveBtn = ISButton:new(16, 380, leaveW, btnH, leaveLbl, self, SN2MembersWindow.onLeaveNetwork)
    self.leaveBtn:initialise()
    self.leaveBtn:setVisible(false)
    self:addChild(self.leaveBtn)

    self:layoutChildren()
    self:refreshMembers()
end

function SN2MembersWindow:layoutChildren()
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local btnH = math.max(24, fontH + 8)
    local rh = self.resizable and self:resizeWidgetHeight() or 0
    local y = self:titleBarHeight() + 10

    self.infoLine1Y = y
    self.infoLine2Y = y + fontH + 6
    self.membersHeaderY = self.infoLine2Y + fontH + 10
    local memListY = self.membersHeaderY + fontH + 5

    local bottomY = self.height - pad - rh - btnH
    self.statusY = bottomY - fontH - 6
    local availH = math.max(120, self.statusY - memListY - fontH - 22)
    local memH = math.max(66, math.floor(availH * 0.60))
    local candH = math.max(54, availH - memH)

    local listW = math.max(140, self.width - pad * 2)
    if self.membersPanel then
        self.membersPanel:setX(pad)
        self.membersPanel:setY(memListY)
        self.membersPanel:setWidth(listW)
        self.membersPanel:setHeight(memH)
        self.membersPanel:rebuildRowWidgets()
    end

    self.candHeaderY = memListY + memH + 10
    local candListY = self.candHeaderY + fontH + 5
    if self.candPanel then
        self.candPanel:setX(pad)
        self.candPanel:setY(candListY)
        self.candPanel:setWidth(listW)
        self.candPanel:setHeight(math.max(48, self.statusY - 6 - candListY))
        self.candPanel:rebuildRowWidgets()
    end

    if self.closeBtn then
        local closeW = math.max(66, measureW(mText("UI_SN2_CloseBtn")) + 18)
        self.closeBtn:setX(self.width - pad - closeW)
        self.closeBtn:setY(bottomY)
        self.closeBtn:setWidth(closeW)
        self.closeBtn:setHeight(btnH)
        if self.refreshBtn then
            local refW = math.max(66, measureW(mText("UI_SN2_Refresh")) + 18)
            self.refreshBtn:setX(self.closeBtn:getX() - 8 - refW)
            self.refreshBtn:setY(bottomY)
            self.refreshBtn:setWidth(refW)
            self.refreshBtn:setHeight(btnH)
        end
    end
    if self.leaveBtn then
        local leaveW = math.max(82, measureW(mText("UI_SN2_MemberLeaveBtn")) + 18)
        self.leaveBtn:setX(pad)
        self.leaveBtn:setY(bottomY)
        self.leaveBtn:setWidth(leaveW)
        self.leaveBtn:setHeight(btnH)
    end
end

function SN2MembersWindow:onResize()
    ISCollapsableWindow.onResize(self)
    self:layoutChildren()
end

function SN2MembersWindow:onClickRefresh()
    self:refreshMembers()
end

function SN2MembersWindow:buildTargetPayload()
    if SN2Net and SN2Net.buildTargetArgs then
        return SN2Net.buildTargetArgs(self.terminalObj, self.wirelessItem)
    end
    return {}
end

function SN2MembersWindow:applyMemberInfo(res)
    if not res or not res.ok then
        if res and res.reason == "NOT_MEMBER" then
            local p = getSpecificPlayer(self.playerNum)
            if p and p.Say then p:Say(mText("UI_SN2_NotMember")) end
            self:close()
            return
        end
        self.statusText = resolveErrorText(res and res.reason or "NOT_FOUND")
        self.membersPanel:setData({}, "")
        self.candPanel:setData({}, "")
        return
    end

    self.networkId = tostring(res.networkId or "")
    self.adminUsername = tostring(res.adminUsername or "")
    self.adminDisplayName = tostring(res.adminDisplayName or res.adminUsername or "")
    self.isAdmin = (res.isAdmin == true)
    self.isSinglePlayer = (res.isSinglePlayer == true)
    self.capacityMultiplier = tonumber(res.capacityMultiplier) or 1.0
    self.memberCount = math.floor(tonumber(res.memberCount) or 0)

    local members = {}
    if res.members then
        local idx = 1
        while res.members[idx] ~= nil do
            table.insert(members, res.members[idx])
            idx = idx + 1
        end
    end
    local candidates = {}
    if res.onlineCandidates then
        local idx = 1
        while res.onlineCandidates[idx] ~= nil do
            table.insert(candidates, res.onlineCandidates[idx])
            idx = idx + 1
        end
    end

    self.membersPanel:setData(members, mText("UI_SN2_MembersEmpty"))
    local candEmpty = ""
    if self.isSinglePlayer then
        candEmpty = mText("UI_SN2_MembersSinglePlayerNote")
    elseif not self.isAdmin then
        candEmpty = mText("UI_SN2_MembersOnlyAdminInvite")
    elseif #candidates == 0 then
        candEmpty = mText("UI_SN2_MembersNoOnlineCandidates")
    end
    self.candPanel:setData(self.isAdmin and candidates or {}, candEmpty)

    if self.leaveBtn then
        self.leaveBtn:setVisible(not self.isSinglePlayer and (not self.isAdmin or self.memberCount <= 1))
    end
end

function SN2MembersWindow:refreshMembers(newTerminalObj, newWirelessItem)
    if newTerminalObj ~= nil then
        self.terminalObj = newTerminalObj
        self.wirelessItem = newWirelessItem
    end
    if not StorageNetwork2 or not self.terminalObj then return end

    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        local gen = (self._reqGen or 0) + 1
        self._reqGen = gen
        SN2Net.request("getMembers", self:buildTargetPayload(), function(res)
            if SN2MembersWindow.instance ~= self or not self:getIsVisible() or self._reqGen ~= gen then
                return
            end
            self:applyMemberInfo(res)
        end)
        return
    end

    local player = getSpecificPlayer(self.playerNum)
    local res = StorageNetwork2.getMemberInfo(self.terminalObj, player)
    self:applyMemberInfo(res)
end

function SN2MembersWindow:onInviteCandidate(targetUsername, displayName)
    if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then return end
    local payload = self:buildTargetPayload()
    payload.targetUsername = targetUsername
    SN2Net.request("inviteMember", payload, function(res)
        if SN2MembersWindow.instance ~= self or not self:getIsVisible() then return end
        if res and res.ok then
            self.statusText = mText("UI_SN2_InviteSent", tostring(displayName or targetUsername))
        else
            self.statusText = resolveErrorText(res and res.reason)
        end
        self:refreshMembers()
    end)
end

function SN2MembersWindow:onKickMember(targetUsername)
    if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then return end
    local payload = self:buildTargetPayload()
    payload.targetUsername = targetUsername
    SN2Net.request("kickMember", payload, function(res)
        if SN2MembersWindow.instance ~= self or not self:getIsVisible() then return end
        if res and res.ok then
            self.statusText = mText("UI_SN2_MemberKickedStatus", tostring(targetUsername))
            self:refreshMembers()
            if SN2TerminalWindow and SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                SN2TerminalWindow.instance:refreshData()
            end
        else
            self.statusText = resolveErrorText(res and res.reason)
        end
    end)
end

function SN2MembersWindow:onTransferAdmin(targetUsername)
    if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then return end
    local payload = self:buildTargetPayload()
    payload.targetUsername = targetUsername
    SN2Net.request("transferAdmin", payload, function(res)
        if SN2MembersWindow.instance ~= self or not self:getIsVisible() then return end
        if res and res.ok then
            self.statusText = mText("UI_SN2_AdminTransferred", tostring(targetUsername))
            self:refreshMembers()
        else
            self.statusText = resolveErrorText(res and res.reason)
        end
    end)
end

function SN2MembersWindow:onLeaveNetwork()
    if not (SN2Net and SN2Net.isMPClient and SN2Net.isMPClient()) then return end
    local payload = self:buildTargetPayload()
    SN2Net.request("leaveNetwork", payload, function(res)
        if res and res.ok then
            local p = getSpecificPlayer(self.playerNum)
            if p and p.Say then p:Say(mText("UI_SN2_LeftNetworkDone")) end
            if SN2TerminalWindow and SN2TerminalWindow.instance and SN2TerminalWindow.instance:getIsVisible() then
                SN2TerminalWindow.instance:close()
            end
            if SN2MembersWindow.instance then
                SN2MembersWindow.instance:close()
            end
        elseif SN2MembersWindow.instance == self and self:getIsVisible() then
            self.statusText = resolveErrorText(res and res.reason)
        end
    end)
end

function SN2MembersWindow:render()
    ISCollapsableWindow.render(self)
    local pad = 16
    local topH = self:titleBarHeight()
    self:setStencilRect(2, topH, math.max(10, self.width - 4), math.max(10, self.height - topH - 2))

    local adminShow = self.adminDisplayName
    if adminShow == "" or adminShow == "__SP__" then
        adminShow = mText("UI_SN2_SelfSurvivor")
    end
    self:drawText(
        mText("UI_SN2_MembersSummary", adminShow, tostring(self.memberCount or 0)),
        pad, self.infoLine1Y, 0.85, 0.92, 1.0, 1.0, UIFont.Small
    )
    local bonusStr, br, bg, bb = formatBonusPct(self.capacityMultiplier)
    self:drawText(
        mText("UI_SN2_MembersBonusLine", bonusStr),
        pad, self.infoLine2Y, br, bg, bb, 1.0, UIFont.Small
    )
    self:drawText(mText("UI_SN2_MembersListHeader"), pad, self.membersHeaderY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    self:drawText(mText("UI_SN2_MembersInviteHeader"), pad, self.candHeaderY, 0.78, 0.92, 1.0, 1.0, UIFont.Small)
    if self.statusText and self.statusText ~= "" then
        self:drawText(self.statusText, pad, self.statusY, 0.96, 0.86, 0.42, 1.0, UIFont.Small)
    end
    self:clearStencilRect()
end

function SN2MembersWindow:close()
    if SN2UIState and SN2UIState.saveWindowRect then
        SN2UIState.saveWindowRect("members", self)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SN2MembersWindow.instance = nil
end

function SN2MembersWindow.openOrFocus(playerNum, terminalObj, wirelessItem)
    if SN2MembersWindow.instance and SN2MembersWindow.instance:getIsVisible() then
        SN2MembersWindow.instance:refreshMembers(terminalObj, wirelessItem)
        SN2MembersWindow.instance:bringToTop()
        return
    end
    local core = getCore()
    local defW = 540
    local defH = 440
    local defX = math.floor((core:getScreenWidth() - defW) / 2)
    local defY = math.floor((core:getScreenHeight() - defH) / 2)
    local x, y, w, h = defX, defY, defW, defH
    if SN2UIState and SN2UIState.restoreWindowRect then
        x, y, w, h = SN2UIState.restoreWindowRect("members", defX, defY, defW, defH, 460, 380)
    end
    local win = SN2MembersWindow:new(x, y, w, h, playerNum, terminalObj, wirelessItem)
    win:initialise()
    win:addToUIManager()
    win:setVisible(true)
    SN2MembersWindow.instance = win
end

-- ============================================================================
-- Invite Confirmation Modal
-- ============================================================================
function SN2MemberInviteModal:new(x, y, width, height, networkId, inviterName, tx, ty, tz)
    local o = ISCollapsableWindow:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.title = mText("UI_SN2_InviteModalTitle")
    o.networkId = tostring(networkId or "")
    o.inviterName = tostring(inviterName or "")
    o.tx = tx
    o.ty = ty
    o.tz = tz
    o.resizable = true
    o.minimumWidth = 360
    o.minimumHeight = 148
    return o
end

function SN2MemberInviteModal:createChildren()
    ISCollapsableWindow.createChildren(self)
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local btnH = math.max(24, fontH + 8)

    self.acceptBtn = ISButton:new(40, 90, 96, btnH, mText("UI_SN2_InviteAcceptBtn"), self, function(modal)
        modal:respond(true)
    end)
    self.acceptBtn:initialise()
    self:addChild(self.acceptBtn)

    self.declineBtn = ISButton:new(160, 90, 96, btnH, mText("UI_SN2_InviteDeclineBtn"), self, function(modal)
        modal:respond(false)
    end)
    self.declineBtn:initialise()
    self:addChild(self.declineBtn)

    self:layoutChildren()
end

function SN2MemberInviteModal:layoutChildren()
    local pad = 16
    local fontH = getTextManager():getFontHeight(UIFont.Small)
    local btnH = math.max(24, fontH + 8)
    local rh = self.resizable and self:resizeWidgetHeight() or 0
    local y = self:titleBarHeight() + 14
    self.msgY = y
    self.netY = y + fontH + 6

    local btnY = self.height - pad - rh - btnH
    local accW = math.max(88, measureW(mText("UI_SN2_InviteAcceptBtn")) + 20)
    local decW = math.max(88, measureW(mText("UI_SN2_InviteDeclineBtn")) + 20)
    local totalW = accW + 12 + decW
    local startX = math.floor((self.width - totalW) / 2)

    if self.acceptBtn then
        self.acceptBtn:setX(startX)
        self.acceptBtn:setY(btnY)
        self.acceptBtn:setWidth(accW)
        self.acceptBtn:setHeight(btnH)
    end
    if self.declineBtn then
        self.declineBtn:setX(startX + accW + 12)
        self.declineBtn:setY(btnY)
        self.declineBtn:setWidth(decW)
        self.declineBtn:setHeight(btnH)
    end
end

function SN2MemberInviteModal:onResize()
    ISCollapsableWindow.onResize(self)
    self:layoutChildren()
end

function SN2MemberInviteModal:respond(accept)
    if SN2Net and SN2Net.isMPClient and SN2Net.isMPClient() then
        SN2Net.request("respondInvite", {
            networkId = self.networkId,
            accept = accept == true,
            tx = self.tx,
            ty = self.ty,
            tz = self.tz,
        }, function(res)
            local p = getSpecificPlayer(0)
            if res and res.ok and res.accepted and p and p.Say then
                p:Say(mText("UI_SN2_InviteAccepted"))
            elseif res and not res.ok and p and p.Say then
                p:Say(resolveErrorText(res.reason))
            end
        end)
    end
    self:close()
end

function SN2MemberInviteModal:render()
    ISCollapsableWindow.render(self)
    local pad = 16
    local topH = self:titleBarHeight()
    self:setStencilRect(2, topH, math.max(10, self.width - 4), math.max(10, self.height - topH - 2))
    self:drawText(mText("UI_SN2_InviteModalBody", self.inviterName), pad, self.msgY, 0.92, 0.96, 1.0, 1.0, UIFont.Small)
    self:drawText(mText("UI_SN2_InviteModalNetId", self.networkId), pad, self.netY, 0.68, 0.78, 0.88, 1.0, UIFont.Small)
    self:clearStencilRect()
end

function SN2MemberInviteModal:close()
    if SN2UIState and SN2UIState.saveWindowRect then
        SN2UIState.saveWindowRect("invite", self)
    end
    self:setVisible(false)
    self:removeFromUIManager()
    SN2MemberInviteModal.instance = nil
end

function SN2MemberInviteModal.show(networkId, inviterName, tx, ty, tz)
    if SN2MemberInviteModal.instance and SN2MemberInviteModal.instance:getIsVisible() then
        SN2MemberInviteModal.instance:close()
    end
    local core = getCore()
    local defW = 400
    local defH = 156
    local defX = math.floor((core:getScreenWidth() - defW) / 2)
    local defY = math.floor((core:getScreenHeight() - defH) / 2)
    local x, y, w, h = defX, defY, defW, defH
    if SN2UIState and SN2UIState.restoreWindowRect then
        x, y, w, h = SN2UIState.restoreWindowRect("invite", defX, defY, defW, defH, 360, 148)
    end
    local modal = SN2MemberInviteModal:new(x, y, w, h, networkId, inviterName, tx, ty, tz)
    modal:initialise()
    modal:addToUIManager()
    modal:setVisible(true)
    SN2MemberInviteModal.instance = modal
end
