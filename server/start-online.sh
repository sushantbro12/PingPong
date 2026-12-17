#!/usr/bin/env bash
set -euo pipefail

# One-command launcher: starts the SpinMaster Ping Pong headless relay server
# and exposes it over the internet via a free Cloudflare Quick Tunnel (wss://...).

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
PORT="${PORT:-8080}"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--port|-p)
			PORT="${2:?Missing port after $1}"
			shift 2
			;;
		*)
			if [[ "$1" =~ ^[0-9]+$ ]]; then
				PORT="$1"
				shift
			else
				echo "Usage: $0 [--port 8080]" >&2
				exit 1
			fi
			;;
	esac
done

GODOT_CMD="${GODOT_BIN:-}"
if [[ -z "$GODOT_CMD" ]]; then
	if command -v godot >/dev/null 2>&1; then
		GODOT_CMD="godot"
	elif command -v godot4 >/dev/null 2>&1; then
		GODOT_CMD="godot4"
	else
		echo "Error: 'godot' (Godot 4.x) was not found in PATH." >&2
		echo "Install Godot or pass GODOT_BIN=/path/to/godot $0" >&2
		exit 1
	fi
fi

if ! command -v cloudflared >/dev/null 2>&1; then
	echo "Error: 'cloudflared' was not found in PATH." >&2
	echo "Install it first:" >&2
	echo "  Arch / CachyOS : sudo pacman -S cloudflared" >&2
	echo "  macOS          : brew install cloudflared" >&2
	echo "  Linux (no root): curl -fsSL -o ~/.local/bin/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 && chmod +x ~/.local/bin/cloudflared" >&2
	exit 1
fi

SERVER_LOG="$(mktemp)"
TUNNEL_LOG="$(mktemp)"
SERVER_PID=""
TUNNEL_PID=""

cleanup() {
	trap - INT TERM EXIT
	if [[ -n "$TUNNEL_PID" ]] && kill -0 "$TUNNEL_PID" 2>/dev/null; then
		kill "$TUNNEL_PID" 2>/dev/null || true
	fi
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
	fi
	wait 2>/dev/null || true
	rm -f "$SERVER_LOG" "$TUNNEL_LOG"
}
trap cleanup INT TERM EXIT

echo "[1/4] Starting SpinMaster dedicated server on port ${PORT}..."
"$GODOT_CMD" --headless --path "$PROJECT_DIR" --script res://server/DedicatedServer.gd -- --port "$PORT" >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!

ready=0
for _ in $(seq 1 40); do
	if ! kill -0 "$SERVER_PID" 2>/dev/null; then
		echo "Dedicated server exited unexpectedly:" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
	if (echo >/dev/tcp/127.0.0.1/"$PORT") 2>/dev/null; then
		ready=1
		break
	fi
	sleep 0.25
done

if [[ "$ready" -ne 1 ]]; then
	echo "Timed out waiting for server on 127.0.0.1:${PORT}:" >&2
	cat "$SERVER_LOG" >&2
	exit 1
fi

echo "[2/4] Opening Cloudflare Quick Tunnel..."
cloudflared tunnel --no-autoupdate --url "http://127.0.0.1:${PORT}" >"$TUNNEL_LOG" 2>&1 &
TUNNEL_PID=$!

HTTPS_URL=""
for _ in $(seq 1 60); do
	if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then
		echo "cloudflared exited unexpectedly:" >&2
		cat "$TUNNEL_LOG" >&2
		exit 1
	fi
	HTTPS_URL="$(grep -Eo 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' "$TUNNEL_LOG" | head -n 1 || true)"
	if [[ -n "$HTTPS_URL" ]]; then
		break
	fi
	sleep 0.5
done

if [[ -z "$HTTPS_URL" ]]; then
	echo "Timed out waiting for public tunnel URL:" >&2
	cat "$TUNNEL_LOG" >&2
	exit 1
fi

WSS_URL="wss://${HTTPS_URL#https://}"
HOST="${HTTPS_URL#https://}"

echo "[3/4] Waiting for public DNS propagation (${HOST})..."
if command -v curl >/dev/null 2>&1; then
	for _ in $(seq 1 45); do
		if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then
			echo "cloudflared exited unexpectedly:" >&2
			cat "$TUNNEL_LOG" >&2
			exit 1
		fi
		if curl -fsS --max-time 3 -H "accept: application/dns-json" "https://1.1.1.1/dns-query?name=${HOST}&type=A" 2>/dev/null | grep -q '"Answer"'; then
			sleep 5
			break
		fi
		sleep 1
	done
else
	sleep 10
fi

echo "[4/4] Server is ready!"
echo ""
echo "=================================================================="
echo "  SpinMaster Ping Pong Server is LIVE over the Internet!"
echo ""
echo "  Public WebSocket URL (share with your friend):"
echo "    ${WSS_URL}"
echo ""
echo "  Local URL (for players on this same PC):"
echo "    ws://127.0.0.1:${PORT}"
echo ""
echo "  How to play:"
echo "    1. Open SpinMaster Ping Pong -> ONLINE 1V1"
echo "    2. Click 'Server: ... (Change)' and paste: ${WSS_URL}"
echo "    3. Host clicks CREATE ROOM and shares the 5-letter Room Code"
echo "    4. Friend enters the Room Code and clicks JOIN ROOM"
echo ""
echo "  Keep this terminal open while playing. Press Ctrl+C to stop."
echo "=================================================================="

while kill -0 "$SERVER_PID" 2>/dev/null && kill -0 "$TUNNEL_PID" 2>/dev/null; do
	sleep 1
done

echo "Server or tunnel process stopped." >&2
exit 1
