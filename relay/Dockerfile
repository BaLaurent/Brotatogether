FROM debian:bookworm-slim

RUN apt-get update \
	&& apt-get install -y --no-install-recommends ca-certificates curl unzip \
	&& rm -rf /var/lib/apt/lists/*

RUN mkdir -p /opt/godot \
	&& curl -fsSL -o /tmp/godot.zip https://github.com/godotengine/godot-builds/releases/download/3.6.2-stable/Godot_v3.6.2-stable_linux_server.64.zip \
	&& unzip /tmp/godot.zip -d /opt/godot \
	&& rm /tmp/godot.zip \
	&& chmod +x /opt/godot/Godot_v3.6.2-stable_linux_server.64

# Build context is the repo root. relay/net is a symlink to the mod's net/ in the repo; replace it with the real files.
COPY relay/ /relay/
RUN rm -rf /relay/net
COPY Pasha-Brotatogether/net /relay/net

ENV RELAY_PORT=27700

# stdbuf: Godot block-buffers stdout when it is not a tty, which would hide the relay log from `docker logs`.
CMD ["stdbuf", "-oL", "-eL", "/opt/godot/Godot_v3.6.2-stable_linux_server.64", "--path", "/relay", "-s", "res://relay_main.gd"]
