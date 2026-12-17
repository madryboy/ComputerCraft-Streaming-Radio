# ComputerCraft-Streaming-Radio

The goal of this project is to enable CC:Tweaked computers in Minecraft to play internet streaming radio stations via in-game speakers.

> This is a modified version of the original project by Liquidthex. See [What's changed](#whats-changed) for the differences.

The project is comprised of three parts:

- **radioTranscodeServer.py**: the transcoding WebSocket server (runs outside Minecraft)
- **streamRadio.lua**: the command-line player for a CC:Tweaked computer
- **radioMonitor.lua**: *(new)* a touch-screen player with saved stations, for a computer with a monitor

---

## What's changed

### radioTranscodeServer.py
- Updated for newer versions of the Python `websockets` library (tested on Python 3.14):
  - The connection handler now takes only the connection object (`handle_client(websocket)`), without the old `path` argument.
  - The old `websocket.closed` checks were replaced (`close_code is None`, or catching `ConnectionClosed`).
- Runs on Windows as well as Linux (Python 3 and ffmpeg on the PATH).

### streamRadio.lua
- **Multiple speakers:** it now finds every connected speaker and plays the same audio on all of them at once. The audio is decoded once and shared, so extra speakers add very little load. It prints how many speakers it found when it starts.
- **Clean shutdown:** pressing Ctrl+T now always closes the WebSocket and stops the speakers. Before, the connection stayed open, so stopping and restarting the script stacked streams on top of each other (overlapping audio) and eventually failed with `Too many websockets already open`.

### radioMonitor.lua (new)
- Touch-screen radio for an **Advanced Monitor**: tap a station to play it, tap it again (or the STOP button) to stop it.
- Saved stations: add your own at the top of the script.
- Volume buttons (`-` / `+`, 10% steps) with a "Volume" label.
- The layout adapts to the monitor size: centered station list, taller buttons on big monitors, and `<` / `>` page buttons when the list doesn't fit.
- Colors for the title bar, buttons, playing and connecting states are set in a small config block.
- Plays on all connected speakers and closes its WebSocket when it stops or switches stations.

### Setup notes
- The `computercraft-server.toml` instructions now use a specific allow rule instead of removing the `$private` rule (see [below](#streamradiolua)), which is safer.
- Added a [Troubleshooting](#troubleshooting) section covering the errors you are most likely to hit.

---

## **radioTranscodeServer.py**:

This multi-threaded Python daemon opens a WebSocket server that transcodes audio from a streaming radio station to DFPWM format for CC:Tweaked computers.
You must run this on a system that is accessible from the in-game computer.

Note: This script requires **ffmpeg 5.1 or later** with dfpwm support. Ubuntu packages are often out of date.
Additionally, ffmpeg has an issue with DNS name resolution (you will get segmentation faults when trying to use a streaming input). On Ubuntu 22.04 you'll need to install and start the package 'nscd' to fix this.
```
sudo apt-get install nscd
sudo systemctl start nscd.service
```

The script also needs the Python `websockets` package:
```
pip install websockets
```

## **streamRadio.lua**:

This Lua script connects to the WebSocket server and plays the transcoded audio on the CC:Tweaked computer's in-game speakers. If several speakers are connected, they all play the same audio.

Note: CC:Tweaked blocks connections to local/private addresses by default. If you are running the daemon on the same machine or network as the minecraft server, edit the computercraft server config file (`serverconfig/computercraft-server.toml` in the world folder, or `config/computercraft-server.toml` on some setups) and add an allow rule **above** the existing `$private` deny rule:

```toml
[[http.rules]]
	host = "127.0.0.1"
	port = 8765
	action = "allow"
```

Use the address of the machine running the daemon as `host` if it isn't the same machine as the Minecraft server (for example `192.168.1.50`), then restart the Minecraft server.

The original instructions suggested changing **host = "$private"** to **host = ""**, which also works but is technically insecure and could allow users on your minecraft server to probe your local network. An allow rule for just the radio server's address and port is safer. Better still would be to use an external server such as AWS or Digital Ocean to host the radioTranscodeServer.py script.

This script will default to try to connect to the radioTranscodeServer.py on 127.0.0.1:8765. If you want to use a different server, you can provide the IP and port as a second argument:
```
streamRadio.lua https://ice4.somafm.com/groovesalad-128-mp3 1.1.1.1:8765
```

Press Ctrl+T to stop. The script closes its connection and silences the speakers on exit.

## **radioMonitor.lua**:

A touch-screen version of `streamRadio.lua` with saved stations. It needs an **Advanced Monitor** (basic monitors don't register clicks) on the side of the computer set in `MONITOR_NAME` (default `top`).

Edit the config block at the top of the script:

```lua
local SERVER = "127.0.0.1:8765"  -- radio server (or pass it as the 1st argument)
local MONITOR_NAME = "top"       -- side/name of the monitor
local TEXT_SCALE = 1             -- 0.5 fits more on small monitors, 1 gives bigger buttons

-- Look & feel (any value from the `colors` API)
local TITLE_COLOR   = colors.blue
local BUTTON_COLOR  = colors.gray
local PLAYING_COLOR = colors.green
local WAIT_COLOR    = colors.orange

-- Saved stations: add as many as you like
local stations = {
    { name = "WEFUNK Radio",        url = "http://s-00.wefunkradio.com:81/wefunk64.mp3" },
    { name = "SomaFM Groove Salad", url = "http://ice1.somafm.com/groovesalad-128-mp3" },
}
```

Run it with:
```
radioMonitor.lua
radioMonitor.lua 1.1.1.1:8765
```
The second form uses a server at a different address. Tap a station to play it, tap it again or press STOP to stop it, and use `-` / `+` for volume. Press Ctrl+T on the computer to quit.

The station URLs are fed to ffmpeg by the server, so they don't have to be MP3: any stream ffmpeg can read works.

---

## Installation:

### On Transcoding Server:
1. Install Python 3
2. Install FFMPEG 5.1 or later
3. Install the Python `websockets` package (`pip install websockets`)
4. Install Name service caching daemon (nscd), on Linux
5. Clone this repository

### On Minecraft server (with CC:Tweaked):
1. Grab the scripts to a computer:
    - ```wget https://raw.githubusercontent.com/liquidthex/ComputerCraft-Streaming-Radio/refs/heads/main/streamRadio.lua streamRadio.lua```
    - For the modified scripts, use the raw links from this repository instead: ```wget <raw link to streamRadio.lua> streamRadio.lua``` and ```wget <raw link to radioMonitor.lua> radioMonitor.lua```

---

## Usage:

1. Run the radioTranscodeServer.py script to start the WebSocket server.
2. Run the streamRadio.lua script on a CC:Tweaked computer and provide the stream (direct MP3) URL as an argument, or run radioMonitor.lua on a computer with an Advanced Monitor and tap a station.

Example:
```
streamRadio.lua https://ice4.somafm.com/groovesalad-128-mp3
```

This should play the SOMA.fm Groove Salad radio station on the CC:Tweaked computer's in-game speakers.

---

## Requirements:

### On Transcoding Server:
- FFMPEG 5.1 or later
- Python 3 with the `websockets` package
- nscd Name service caching daemon (Linux)
- Ability for minecraft server to reach TCP port 8765
### On Minecraft server:
- CC:Tweaked
- Websockets enabled
- Optionally: Tweak computercraft server config to enable local network access.
- Computer with one or more speakers attached (adjacent, or through wired modems)
- For `radioMonitor.lua`: an Advanced Monitor

---

## Troubleshooting:

| Problem | Likely cause and fix |
| --- | --- |
| `Failed to connect: Could not connect` | CC:Tweaked is blocking the address. Add the allow rule shown above to `computercraft-server.toml` and restart the Minecraft server. Also use `127.0.0.1` rather than `localhost`. |
| `attempt to use a closed file` right after connecting | The server dropped the connection. Check the radioTranscodeServer.py console for the real error. |
| Server error: `handle_client() missing 1 required positional argument: 'path'` | The server was written for an older `websockets` version. Use the updated server (the handler takes only the connection), or install an older version with `pip install "websockets<14"`. |
| Server error: `'ServerConnection' object has no attribute 'closed'` | Same cause: replace `websocket.closed` checks with `websocket.close_code is None`. |
| `Too many websockets already open` | Old connections were never closed. Reboot the computer (Ctrl+R) and restart the radio server. If you need more at once, raise `max_websockets` in the `[http]` section of `computercraft-server.toml`. Use the updated scripts, which close their connection on exit. |
| Audio overlaps or doubles up after restarting | Old streams are still running. Restart the radio server and use the updated scripts. |
| Sound only comes from one speaker | Make sure every speaker is touching the computer or connected through a wired modem that has been right-clicked (red). Run `peripherals` to check. The updated scripts play on all speakers found. |
| Tapping the monitor does nothing | `radioMonitor.lua` needs an **Advanced Monitor**, and `MONITOR_NAME` must match its side. |
| Volume buttons or label missing | The monitor is too narrow. Lower `TEXT_SCALE` to `0.5`. |

---

## Credits:
Designed by Liquidthex (https://liquidthex.com) and ChatGPT o1-preview

Modifications (multi-speaker support, clean shutdown, `radioMonitor.lua`, `websockets` compatibility, documentation) made with help from Claude (Anthropic).

## License

This project is licensed under the MIT License. See the [LICENSE](./LICENSE) file for details.
