-- radioMonitor.lua
-- Touch-screen radio for ComputerCraft. Tap a station on the monitor to play
-- it, tap it again (or the STOP button) to stop. Uses the same websocket
-- radio server (radioTranscodeServer.py) as streamRadio.lua.
--
-- Usage: radioMonitor [server_ip:port]
-- Quit with Ctrl+T.

local dfpwm = require("cc.audio.dfpwm")

-------------------------------------------------------------------------------
-- CONFIG - edit these
-------------------------------------------------------------------------------
local SERVER = "127.0.0.1:8765"  -- radio server (or pass it as the 1st argument)
local MONITOR_NAME = "top"       -- side/name of the monitor
local TEXT_SCALE = 1             -- 0.5 fits more on small monitors, 1 gives bigger buttons
local BUFFER_SIZE = 10           -- audio chunks kept buffered

-- Look & feel (any value from the `colors` API)
local TITLE_COLOR   = colors.blue    -- title bar
local BUTTON_COLOR  = colors.gray    -- idle station buttons
local PLAYING_COLOR = colors.green   -- station that is playing
local WAIT_COLOR    = colors.orange  -- station that is connecting

-- Saved stations: add as many as you like
local stations = {
    { name = "WEFUNK Radio",         url = "http://s-00.wefunkradio.com:81/wefunk64.mp3" },
    { name = "SomaFM Groove Salad",  url = "http://ice1.somafm.com/groovesalad-128-mp3" },
	{ name = "106.9 The X - London",  url = "https://ice23.securenetsystems.net/CIXXFM" },
	{ name = "103.1 Fresh Radio (CFHK-FM)",  url = "https://live.leanstream.co/CFHKFM-MP3" },
	{ name = "91.5 The Beat",  url = "https://live.leanstream.co/CKBTFM-MP3" },
	{ name = "FM96 (95.9 FM — CFPL-FM)",  url = "https://live.leanstream.co/CFPLFM-MP3" },
}
-------------------------------------------------------------------------------

local args = { ... }
if args[1] then SERVER = args[1] end

if #stations == 0 then
    print("No stations configured. Add some at the top of the script.")
    return
end

local speakers = { peripheral.find("speaker") }
if #speakers == 0 then
    print("Speaker not found.")
    return
end

local mon = peripheral.wrap(MONITOR_NAME)
if not mon or peripheral.getType(MONITOR_NAME) ~= "monitor" then
    mon = peripheral.find("monitor")
end
if not mon then
    print("Monitor not found.")
    return
end
local monName = peripheral.getName(mon)
mon.setTextScale(TEXT_SCALE)

-------------------------------------------------------------------------------
-- State
-------------------------------------------------------------------------------
local state = {
    current = nil,     -- index of the selected station
    playing = false,   -- true once audio is actually playing
    status = "Stopped",
    volume = 1.0,      -- 0.0 - 1.0
    page = 1,
}

local request = nil    -- pending request from the UI: {station = i} or {stop = true}
local activeWs = nil   -- websocket currently open (for cleanup)
local buttons = {}     -- clickable areas, rebuilt on every draw

-------------------------------------------------------------------------------
-- Drawing
-------------------------------------------------------------------------------
local draw  -- forward declaration

local function addButton(x1, y1, x2, y2, label, bg, fg, action)
    local width = x2 - x1 + 1
    if width <= 0 then return end

    mon.setBackgroundColor(bg)
    mon.setTextColor(fg)

    local text = label
    if #text > width then text = text:sub(1, width) end
    local padL = math.floor((width - #text) / 2)
    local line = string.rep(" ", padL) .. text .. string.rep(" ", width - padL - #text)
    local textRow = y1 + math.floor((y2 - y1) / 2)

    for y = y1, y2 do
        mon.setCursorPos(x1, y)
        if y == textRow then
            mon.write(line)
        else
            mon.write(string.rep(" ", width))
        end
    end

    if action then
        buttons[#buttons + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2, action = action }
    end
end

local function wake()
    os.queueEvent("radio_wake")
end

local function requestStart(i)
    request = { station = i }
    wake()
end

local function requestStop()
    request = { stop = true }
    wake()
end

local function onStationTap(i)
    if state.current == i then
        requestStop()   -- tapping the active station stops it
    else
        requestStart(i)
    end
end

local function changeVolume(delta)
    local v = math.floor((state.volume + delta) * 10 + 0.5) / 10
    state.volume = math.max(0, math.min(1, v))
    draw()
end

draw = function()
    local w, h = mon.getSize()
    buttons = {}

    mon.setBackgroundColor(colors.black)
    mon.clear()

    -- Bigger monitors get taller bars/buttons and more breathing room
    local big = h >= 15
    local titleH = big and 3 or 1
    local ctrlH = big and 3 or 1
    local margin = math.max(1, math.floor(w * 0.06))
    local L, R = margin + 1, w - margin     -- left/right edge of the content

    local ctrlTop = h - ctrlH + 1
    local statusY = ctrlTop - 1 - (big and 1 or 0)

    -- Station area sits between the title and the status line
    local areaTop = titleH + 2
    local areaBottom = statusY - 1 - (big and 1 or 0)
    local areaRows = math.max(1, areaBottom - areaTop + 1)

    -- Pick the roomiest button style where every station fits on one page
    local styles = big and { { 3, 1 }, { 2, 1 }, { 1, 1 }, { 1, 0 } } or { { 1, 1 }, { 1, 0 } }
    local bh, gap = 1, 0
    local fits = false
    for _, st in ipairs(styles) do
        if #stations * st[1] + (#stations - 1) * st[2] <= areaRows then
            bh, gap, fits = st[1], st[2], true
            break
        end
    end
    local step = bh + gap
    local perPage = fits and #stations or math.max(1, math.floor((areaRows + gap) / step))
    local pages = math.ceil(#stations / perPage)
    if state.page > pages then state.page = pages end
    if state.page < 1 then state.page = 1 end

    -- Title bar (+ page arrows when the list doesn't fit)
    local title = "RADIO"
    if pages > 1 then title = title .. " " .. state.page .. "/" .. pages end
    addButton(1, 1, w, titleH, title, TITLE_COLOR, colors.white)
    if pages > 1 then
        addButton(1, 1, 3, titleH, "<", colors.gray, colors.white, function()
            state.page = state.page - 1
            if state.page < 1 then state.page = pages end
            draw()
        end)
        addButton(w - 2, 1, w, titleH, ">", colors.gray, colors.white, function()
            state.page = state.page + 1
            if state.page > pages then state.page = 1 end
            draw()
        end)
    end

    -- Stations, centered vertically in the area
    local first = (state.page - 1) * perPage + 1
    local last = math.min(#stations, first + perPage - 1)
    local count = last - first + 1
    local used = count * bh + (count - 1) * gap
    local startY = areaTop + math.max(0, math.floor((areaRows - used) / 2))

    for i = first, last do
        local y = startY + (i - first) * step
        local selected = (state.current == i)
        local bg, fg, label = BUTTON_COLOR, colors.white, stations[i].name
        if selected then
            bg = state.playing and PLAYING_COLOR or WAIT_COLOR
            fg = colors.black
            label = string.char(16) .. " " .. label   -- ► marker
        end
        addButton(L, y, R, y + bh - 1, label, bg, fg, function()
            onStationTap(i)
        end)
    end

    -- Status line (centered; green when playing)
    local s = state.status
    local sw = R - L + 1
    if #s > sw then s = s:sub(1, sw) end
    mon.setBackgroundColor(colors.black)
    if state.playing then
        mon.setTextColor(colors.lime)
    elseif state.current then
        mon.setTextColor(colors.orange)
    else
        mon.setTextColor(colors.lightGray)
    end
    mon.setCursorPos(L + math.floor((sw - #s) / 2), statusY)
    mon.write(s)

    -- Controls: STOP on the left, volume on the right
    local wide = (R - L + 1) >= 30     -- roomy buttons only when the width allows
    local stopW = wide and 10 or 6
    local bw = wide and 5 or 3         -- width of the - / + buttons
    local lw = wide and 9 or 5         -- width of the volume label
    local cluster = bw * 2 + lw

    addButton(L, ctrlTop, L + stopW - 1, h, "STOP", colors.red, colors.white, requestStop)
    if (R - L + 1) >= stopW + 1 + cluster then
        local plusX = R - bw + 1
        local labelX = plusX - lw
        local minusX = labelX - bw
        addButton(minusX, ctrlTop, minusX + bw - 1, h, "-", BUTTON_COLOR, colors.white, function()
            changeVolume(-0.1)
        end)
        addButton(labelX, ctrlTop, plusX - 1, h, math.floor(state.volume * 100 + 0.5) .. "%", colors.black, colors.white)
        addButton(plusX, ctrlTop, R, h, "+", BUTTON_COLOR, colors.white, function()
            changeVolume(0.1)
        end)
    end
end

-------------------------------------------------------------------------------
-- Audio
-------------------------------------------------------------------------------
local function stopSpeakers()
    for _, spk in ipairs(speakers) do
        pcall(spk.stop)
    end
end

-- Play one decoded buffer on every speaker at the same time
local function playOnAll(buffer)
    local fns = {}
    for _, spk in ipairs(speakers) do
        fns[#fns + 1] = function()
            while not spk.playAudio(buffer, state.volume) do
                os.pullEvent("speaker_audio_empty")
            end
        end
    end
    parallel.waitForAll(table.unpack(fns))
end

-- Receives + plays one stream until the server closes the connection
-- (or until the caller aborts it through parallel.waitForAny)
local function runSession(ws, station)
    local audioBuffer = {}
    local decoder = dfpwm.make_decoder()
    local started = false

    local function receive()
        while true do
            local data = ws.receive()
            if data == nil then return end  -- connection closed
            audioBuffer[#audioBuffer + 1] = data
            if #audioBuffer > BUFFER_SIZE then
                table.remove(audioBuffer, 1)
            end
        end
    end

    local function play()
        while true do
            if #audioBuffer > 0 then
                local data = table.remove(audioBuffer, 1)
                local ok, decoded = pcall(decoder, data)
                if ok then
                    if not started then
                        started = true
                        state.playing = true
                        state.status = "Playing: " .. station.name
                        draw()
                    end
                    playOnAll(decoded)
                end
            else
                sleep(0.05)
            end
        end
    end

    parallel.waitForAny(receive, play)
end

-------------------------------------------------------------------------------
-- Playback manager: reacts to requests from the UI
-------------------------------------------------------------------------------
local function waitForRequest()
    while request == nil do
        os.pullEvent("radio_wake")
    end
end

local function manager()
    local nextStation = nil

    while true do
        if request == nil and nextStation == nil then
            os.pullEvent("radio_wake")
        end

        if request ~= nil then
            local req = request
            request = nil
            if req.stop then
                nextStation = nil
                state.current = nil
                state.playing = false
                state.status = "Stopped"
                stopSpeakers()
                draw()
            else
                nextStation = req.station
            end
        end

        if nextStation ~= nil then
            local idx = nextStation
            nextStation = nil
            local station = stations[idx]

            stopSpeakers()
            state.current = idx
            state.playing = false
            state.status = "Connecting..."
            draw()

            local ws, err = http.websocket("ws://" .. SERVER)
            if not ws then
                state.current = nil
                state.status = "Failed: " .. tostring(err)
                draw()
            elseif request ~= nil then
                -- Another button was tapped while connecting: drop this one
                ws.close()
            else
                activeWs = ws
                ws.send(textutils.serializeJSON({ stream_url = station.url }))
                state.status = "Buffering..."
                draw()

                parallel.waitForAny(function()
                    runSession(ws, station)
                end, waitForRequest)

                -- Always close so the server stops ffmpeg and the slot is freed
                pcall(ws.close)
                activeWs = nil
                stopSpeakers()
                state.playing = false

                if request == nil then
                    -- The stream ended by itself (server closed the connection)
                    state.current = nil
                    state.status = "Stream ended"
                    draw()
                end
            end
        end
    end
end

-------------------------------------------------------------------------------
-- Touch handling
-------------------------------------------------------------------------------
local function ui()
    draw()
    while true do
        local event, side, x, y = os.pullEvent()
        if event == "monitor_touch" and side == monName then
            for _, b in ipairs(buttons) do
                if x >= b.x1 and x <= b.x2 and y >= b.y1 and y <= b.y2 then
                    b.action()
                    break
                end
            end
        elseif event == "monitor_resize" and side == monName then
            draw()
        end
    end
end

-------------------------------------------------------------------------------
-- Main
-------------------------------------------------------------------------------
print("Radio running. Tap the monitor to pick a station.")
print("Press Ctrl+T to quit.")

-- pcall so Ctrl+T ("Terminated") still runs the cleanup below
local ok, runErr = pcall(parallel.waitForAny, ui, manager)

pcall(function()
    if activeWs then activeWs.close() end
end)
stopSpeakers()
pcall(function()
    mon.setBackgroundColor(colors.black)
    mon.clear()
    mon.setCursorPos(1, 1)
end)

if not ok and runErr ~= "Terminated" then
    printError(runErr)
end
print("Radio stopped.")