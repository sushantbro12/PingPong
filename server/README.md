# SpinMaster Ping Pong — Online Relay Server

Headless WebSocket matchmaker & physics-referee server for Windows, macOS, and Linux clients.

## Option 1: Run from Godot CLI (Source)
```bash
godot --headless --script res://server/DedicatedServer.gd -- --port 8080
```

## Option 2: Run from an Exported Game Binary (Linux / Windows / macOS)
Any exported desktop build also includes the dedicated relay server:
```bash
./SpinMasterPingPong.x86_64 --headless -- --server --port 8080
```

## Option 3: Deploy with Docker (Public Internet / `wss://`)
```bash
docker build -f server/Dockerfile -t spinmaster-relay .
docker run -p 8080:8080 -e PORT=8080 spinmaster-relay
```
Put this behind a TLS reverse proxy (Fly.io, Railway, Render, Caddy, or Nginx) so players can connect via `wss://your-relay.example.com`.

## Option 4: Direct Host / Join (No Relay Needed)
Players can also click **ONLINE 1V1 → HOST DIRECT MATCH** inside the game. The host starts an embedded WebSocket server on port `8765` (with automatic UPnP port mapping attempt) and friends join via `HOST_IP:8765`.
