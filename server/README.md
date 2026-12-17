# SpinMaster Ping Pong — Room-Code Relay Server

Headless WebSocket room-code relay & physics-referee server so any player on Windows, macOS, or Linux can create a room and invite a friend over the internet using only a 5-character room code.

## 1. Run Locally (Source or Exported Binary)
```bash
# From source:
godot --headless --script res://server/DedicatedServer.gd -- --port 8080

# Or from any exported Windows / Linux / macOS build:
./SpinMasterPingPong.x86_64 --headless -- --server --port 8080
```

## 2. Expose Over the Internet (Quick Tunnel or Cloud Hosting)
- **Quick Tunnel (zero config)**:
  Run the server on port `8080` and run `cloudflared tunnel --url http://localhost:8080` to get a `wss://...trycloudflare.com` URL.
- **Permanent Cloud Deploy (Docker — Fly.io / Railway / Render / VPS)**:
  ```bash
  docker build -f server/Dockerfile -t spinmaster-relay .
  docker run -p 8080:8080 -e PORT=8080 spinmaster-relay
  ```

Once hosted at a `wss://...` URL, set `DEFAULT_RELAY_URL` in `scripts/GameState.gd` (or click **Server: ... (Change)** at the bottom of the Online Room screen once) so players only need to click **CREATE ROOM** or enter a **Room Code**.
