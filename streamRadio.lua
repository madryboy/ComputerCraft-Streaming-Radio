-- Import the DFPWM module
local dfpwm = require("cc.audio.dfpwm")

-- Find ALL connected speakers (adjacent or on the wired modem network)
local speakers = { peripheral.find("speaker") }
if #speakers == 0 then
    print("Speaker not found.")
    return
end
print("Found " .. #speakers .. " speaker(s).")

-- Get command-line arguments
local args = {...}

-- Check if the stream URL is provided
if #args < 1 then
    print("Usage: streamRadio <stream_url> [server_ip:port]")
    return
end

local stream_url = args[1]

-- Use provided server_ip:port or default to localhost:8765
local server_ip_port = args[2] or "127.0.0.1:8765"
local url = "ws://" .. server_ip_port

-- Connect to the server
local ws, err = http.websocket(url)
if not ws then
    print("Failed to connect:", err)
    return
end

-- Send the stream URL to the server
local request = { stream_url = stream_url }
ws.send(textutils.serializeJSON(request))

print("Connected to the streaming server.")

local audioBuffer = {}
local BUFFER_SIZE = 10  -- Adjust buffer size as needed

-- Create a DFPWM decoder
local decoder = dfpwm.make_decoder()

-- Variable to control the main loop
local running = true

-- Play one decoded buffer on every speaker at the same time
local function playOnAll(decoded)
    local fns = {}
    for _, spk in ipairs(speakers) do
        fns[#fns + 1] = function()
            while not spk.playAudio(decoded) do
                os.pullEvent("speaker_audio_empty")
            end
        end
    end
    parallel.waitForAll(table.unpack(fns))
end

-- Function to play audio from the buffer
local function playAudio()
    while running do
        if #audioBuffer > 0 then
            local data = table.remove(audioBuffer, 1)
            -- Decode the DFPWM data once (shared by all speakers)
            local success, decoded_or_error = pcall(decoder, data)
            if success then
                local decoded = decoded_or_error
                -- Play the decoded audio on all speakers
                local play_success, play_err = pcall(playOnAll, decoded)
                if not play_success then
                    print("Error playing audio:", play_err)
                end
            else
                print("Error decoding audio:", decoded_or_error)
            end
        else
            os.sleep(0.05)
        end
    end
end

-- Function to receive audio data
local function receiveAudio()
    while running do
        local data, err = ws.receive()
        if data then
            table.insert(audioBuffer, data)
            -- Keep buffer from growing indefinitely
            if #audioBuffer > BUFFER_SIZE then
                table.remove(audioBuffer, 1)
            end
        else
            if err then
                print("WebSocket receive error:", err)
            else
                print("WebSocket closed by server.")
            end
            running = false
            break
        end
    end
end

print("Starting audio playback...")

-- pcall so Ctrl+T (which throws "Terminated") doesn't skip the cleanup below
local ok, runErr = pcall(parallel.waitForAny, playAudio, receiveAudio)
running = false

-- Always close the websocket so the server stops ffmpeg
pcall(ws.close)

-- Stop any audio still queued on the speakers
for _, spk in ipairs(speakers) do
    pcall(spk.stop)
end

print("Audio playback ended.")
