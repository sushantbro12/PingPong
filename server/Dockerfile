FROM ubuntu:24.04

ARG GODOT_VERSION=4.8
ARG GODOT_STATUS=stable

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl unzip \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/godot.zip \
    "https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}-${GODOT_STATUS}/Godot_v${GODOT_VERSION}-${GODOT_STATUS}_linux.x86_64.zip" \
    && unzip -q /tmp/godot.zip -d /tmp/godot \
    && mv /tmp/godot/Godot_* /usr/local/bin/godot \
    && chmod +x /usr/local/bin/godot \
    && rm -rf /tmp/godot.zip /tmp/godot

WORKDIR /app
COPY project.godot ./
COPY scenes ./scenes
COPY scripts ./scripts
COPY server ./server
COPY assets ./assets

RUN godot --headless --import || true

ENV PORT=8080
EXPOSE 8080

CMD ["godot", "--headless", "--script", "res://server/DedicatedServer.gd"]
