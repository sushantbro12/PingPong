# SpinMaster Ping Pong — Easy Online Server Setup Guide

Run the headless WebSocket room-code relay & physics-referee server so you and a friend anywhere over the internet (Windows, macOS, or Linux) can play 1v1 using a 5-character room code. 
 
---

## Option A: Fastest Setup (1 Command, Zero Port Forwarding)

Uses **Cloudflare Quick Tunnels** (`trycloudflare.com`) — free, no account needed, automatic TLS (`wss://`), and works behind home Wi-Fi / CGNAT routers.

### 1. Prerequisites
- **Godot 4.8+** (`godot` in `PATH`) — or an exported SpinMaster binary
- **`cloudflared`**:
  - **Arch / CachyOS**: `sudo pacman -S cloudflared`
  - **Linux (user-local, no sudo)**:
    ```bash
    mkdir -p ~/.local/bin
    curl -fsSL -o ~/.local/bin/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
    chmod +x ~/.local/bin/cloudflared
    ```
  - **macOS**: `brew install cloudflared`
  - **Windows (PowerShell)**: `winget install Cloudflare.cloudflared`

### 2. Start & Expose the Server
From the project root:
```bash
./server/start-online.sh
```
*(Optional custom port: `./server/start-online.sh --port 8080`)*

Wait ~3–5 seconds. It will print a public WebSocket URL like:
```text
wss://random-words-here.trycloudflare.com
```
Keep that terminal open while playing (press `Ctrl+C` when done).

> **Note:** Quick Tunnel URLs change each time you restart `cloudflared`. Share the new `wss://...` URL with your friend whenever you restart the tunnel.

---

## Option B: Manual 2-Terminal Setup (Works on Any OS / Exported Build)

**Terminal 1 — Start the game server:**
```bash
# From source:
godot --headless --script res://server/DedicatedServer.gd -- --port 8080

# OR from an exported Linux / macOS / Windows build (no Godot install needed):
./SpinMasterPingPong.x86_64 --headless -- --server --port 8080
```

**Terminal 2 — Expose port `8080` to the internet:**
```bash
cloudflared tunnel --url http://127.0.0.1:8080
```
Copy the `https://....trycloudflare.com` URL printed by `cloudflared` and replace `https://` with `wss://` (note: the game also auto-converts `https://...` or bare domains to `wss://...`).

---

## How Players Connect In-Game

Both **you** and **your friend** do this once per tunnel URL:

1. Open **SpinMaster Ping Pong** -> click **ONLINE 1V1**.
2. At the bottom of the Online Room card, click **`Server: ws://127.0.0.1:8080  (Change)`**.
3. Paste the public URL (e.g. `wss://random-words-here.trycloudflare.com`).
4. **Player 1 (Host)**: Click **CREATE ROOM** -> click **COPY CODE** -> send the 5-character room code (e.g. `K7P9M`) to your friend.
5. **Player 2 (Friend)**: Type the room code into **ENTER ROOM CODE** -> click **JOIN ROOM** (or press Enter). The match starts automatically!

---

## Option C: Permanent Cloud Server (Same URL Forever)

If you want a permanent `wss://` URL so players never need to re-enter it, deploy `server/Dockerfile` to any container host (Fly.io, Railway, Render, or a VPS):

```bash
docker build -f server/Dockerfile -t spinmaster-relay .
docker run -p 8080:8080 -e PORT=8080 spinmaster-relay
```

Once deployed, you can also update `DEFAULT_RELAY_URL` in `scripts/GameState.gd` before exporting builds so **CREATE ROOM** / **JOIN ROOM** works out of the box with zero configuration.

---

## Option D: Direct Port Forwarding (No Tunnel)

If you have router access and a public IPv4 address (no CGNAT):
1. Run the server on port `8080` (it listens on `0.0.0.0:8080` by default).
2. Forward **TCP port `8080`** on your router to your host PC's LAN IP (and allow TCP `8080` in your OS firewall).
3. Friends enter `ws://YOUR_PUBLIC_IP:8080` (or simply `YOUR_PUBLIC_IP:8080`) in the **Server** box.

---

## Troubleshooting

- **"Could not connect to room server"**:
  - Make sure both the Godot server and `cloudflared` are still running.
  - Check that the URL starts with `wss://` (for tunnels/HTTPS hosts) or `ws://` (for `127.0.0.1` / LAN IP).
  - Wait 5–10 seconds after `cloudflared` prints the URL for DNS propagation before clicking **CREATE ROOM**.
- **"Port 8080 already in use"**:
  - Run on another port: `./server/start-online.sh --port 8081`.
