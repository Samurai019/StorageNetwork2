-- ============================================================================
-- SN2_UIState.lua: Persistent UI Window Rectangles & Preferences
-- Stores section.key=value entries in Zomboid/Lua/StorageNetwork2_ui_state.ini
-- so all StorageNetwork2 windows remember position, size, and user toggles
-- across closes, save reloads, and full game restarts.
-- ============================================================================

SN2UIState = SN2UIState or {}

local STATE_FILE = "StorageNetwork2_ui_state.ini"
local loaded = false
local stateCache = {}

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function sanitizeStr(v)
    local s = tostring(v or "")
    s = s:gsub("[\r\n]", " ")
    return s
end

local function decodeValue(raw)
    if raw == "true" then
        return true
    elseif raw == "false" then
        return false
    elseif string.match(raw, "^%-?%d+$") or string.match(raw, "^%-?%d+%.%d+$") then
        return tonumber(raw)
    end
    return raw
end

local function encodeValue(val)
    local tv = type(val)
    if tv == "boolean" then
        return val and "true" or "false"
    elseif tv == "number" then
        if val == math.floor(val) then
            return string.format("%d", val)
        end
        return tostring(val)
    elseif tv == "string" then
        return sanitizeStr(val)
    end
    return nil
end

local function ensureLoaded()
    if loaded then return end
    loaded = true
    stateCache = {}
    if not getFileReader then return end

    local ok, reader = pcall(getFileReader, STATE_FILE, false)
    if not ok or not reader then return end

    pcall(function()
        while true do
            local line = reader:readLine()
            if not line then break end
            local trimmed = trim(line)
            if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" and trimmed:sub(1, 1) ~= ";" then
                local eqPos = string.find(trimmed, "=", 1, true)
                if eqPos and eqPos > 1 then
                    local fullKey = trim(trimmed:sub(1, eqPos - 1))
                    local rawVal = trimmed:sub(eqPos + 1)
                    local dotPos = string.find(fullKey, ".", 1, true)
                    if dotPos and dotPos > 1 and dotPos < #fullKey then
                        local sec = fullKey:sub(1, dotPos - 1)
                        local key = fullKey:sub(dotPos + 1)
                        stateCache[sec] = stateCache[sec] or {}
                        stateCache[sec][key] = decodeValue(rawVal)
                    end
                end
            end
        end
    end)
    pcall(function() reader:close() end)
end

local function writeAllToDisk()
    if not getFileWriter then return end
    local ok, writer = pcall(getFileWriter, STATE_FILE, true, false)
    if not ok or not writer then return end

    pcall(function()
        writer:write("# StorageNetwork2 Persistent UI State\r\n")
        local secNames = {}
        for sec, _ in pairs(stateCache) do
            table.insert(secNames, sec)
        end
        table.sort(secNames)
        for _, sec in ipairs(secNames) do
            local tbl = stateCache[sec]
            if type(tbl) == "table" then
                local keys = {}
                for k, _ in pairs(tbl) do
                    table.insert(keys, k)
                end
                table.sort(keys)
                for _, k in ipairs(keys) do
                    local encoded = encodeValue(tbl[k])
                    if encoded ~= nil then
                        writer:write(sanitizeStr(sec) .. "." .. sanitizeStr(k) .. "=" .. encoded .. "\r\n")
                    end
                end
            end
        end
    end)
    pcall(function() writer:close() end)
end

function SN2UIState.getSection(name)
    if type(name) ~= "string" or name == "" then return nil end
    ensureLoaded()
    local sec = stateCache[name]
    if type(sec) ~= "table" then return nil end
    local copy = {}
    local hasAny = false
    for k, v in pairs(sec) do
        copy[k] = v
        hasAny = true
    end
    if not hasAny then return nil end
    return copy
end

function SN2UIState.setSection(name, data)
    if type(name) ~= "string" or name == "" then return end
    ensureLoaded()
    if type(data) ~= "table" then
        stateCache[name] = nil
    else
        local copy = {}
        for k, v in pairs(data) do
            local tv = type(v)
            if tv == "number" or tv == "boolean" or tv == "string" then
                copy[tostring(k)] = v
            end
        end
        stateCache[name] = copy
    end
    writeAllToDisk()
end

function SN2UIState.saveWindowRect(name, win)
    if not win or type(name) ~= "string" or name == "" then return end
    local x = win.getX and math.floor(win:getX() + 0.5) or nil
    local y = win.getY and math.floor(win:getY() + 0.5) or nil
    local w = win.getWidth and math.floor(win:getWidth() + 0.5) or nil
    local h = win.getHeight and math.floor(win:getHeight() + 0.5) or nil
    if not x or not y or not w or not h then return end
    local prev = SN2UIState.getSection(name) or {}
    prev.x = x
    prev.y = y
    prev.w = w
    prev.h = h
    SN2UIState.setSection(name, prev)
end

function SN2UIState.restoreWindowRect(name, defX, defY, defW, defH, minW, minH)
    local core = getCore and getCore() or nil
    local screenW = (core and core.getScreenWidth and core:getScreenWidth()) or 1920
    local screenH = (core and core.getScreenHeight and core:getScreenHeight()) or 1080
    local saved = SN2UIState.getSection(name)

    local mw = minW or 200
    local mh = minH or 120
    local w = (saved and type(saved.w) == "number") and math.floor(saved.w + 0.5) or defW
    local h = (saved and type(saved.h) == "number") and math.floor(saved.h + 0.5) or defH

    w = math.max(mw, math.min(w, math.max(mw, screenW - 20)))
    h = math.max(mh, math.min(h, math.max(mh, screenH - 20)))

    local x = (saved and type(saved.x) == "number") and math.floor(saved.x + 0.5) or defX
    local y = (saved and type(saved.y) == "number") and math.floor(saved.y + 0.5) or defY

    x = math.max(0, math.min(x, math.max(0, screenW - w)))
    y = math.max(0, math.min(y, math.max(0, screenH - h)))
    return x, y, w, h
end
