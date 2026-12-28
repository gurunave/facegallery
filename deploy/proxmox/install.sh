#!/usr/bin/env bash
# Installs (or updates) the Facegallery server on a Debian/Ubuntu machine and runs it
# as a systemd service. create-ct.sh runs this inside the new Proxmox container, but it
# also works on its own on any Ubuntu 24.04 / Debian 12+ machine or VM:
#
#   curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/main/deploy/proxmox/install.sh | sudo ADMIN_PIN=1234 bash
#
# Run it again at any time to update to the latest code; photos and settings are kept.
#
# Settings (environment variables, all optional):
#   ADMIN_PIN         PIN for uploads and admin changes.
#   CF_TUNNEL_TOKEN   Cloudflare Tunnel token: installs cloudflared as a service with it.
#   FG_REPO           Git repository (default https://github.com/gurunave/facegallery.git)
#   FG_BRANCH         Branch to run (default main)
#   FG_PORT           Port the server listens on (default 8000)
#   (ADMIN_PIN, FG_BRANCH and FG_PORT are remembered: an update keeps them unless given again.)
#   FG_PRELOAD_MODEL  1 = download the ~280 MB face model now instead of on the first upload (default 1)
set -euo pipefail

# create-ct.sh hands its settings over in this file.
HANDOFF=/root/facegallery-install.env
if [[ -f $HANDOFF ]]; then
  # shellcheck disable=SC1090
  source "$HANDOFF"
  rm -f "$HANDOFF"
fi

APP_DIR=/opt/facegallery
DATA_DIR=/var/lib/facegallery
ENV_FILE=/etc/facegallery/facegallery.env

# On an update, keep the PIN, branch and port chosen last time unless new ones are given.
saved() { [[ -f $ENV_FILE ]] && sed -n "s/^$1=//p" "$ENV_FILE" || true; }
ADMIN_PIN=${ADMIN_PIN:-$(saved ADMIN_PIN)}
FG_BRANCH=${FG_BRANCH:-$(saved FG_BRANCH)}
FG_PORT=${FG_PORT:-$(saved FG_PORT)}
FG_REPO=${FG_REPO:-https://github.com/gurunave/facegallery.git}
FG_BRANCH=${FG_BRANCH:-main}
FG_PORT=${FG_PORT:-8000}
FG_PRELOAD_MODEL=${FG_PRELOAD_MODEL:-1}
SVC_USER=facegallery

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "run as root (sudo)."
command -v apt-get >/dev/null || die "this script needs a Debian or Ubuntu system."

if [[ ${ADMIN_PIN:-} =~ [[:space:]\"\'\\\$\`] ]]; then
  die "ADMIN_PIN can't contain spaces, quotes, backslashes, \$ or backticks."
fi

say "Installing system packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends \
  ca-certificates curl git python3 python3-venv python3-dev python3-pip build-essential
# OpenCV (headless) still loads glib; the package was renamed in Ubuntu 24.04.
apt-get install -y -q --no-install-recommends libglib2.0-0t64 2>/dev/null \
  || apt-get install -y -q --no-install-recommends libglib2.0-0

say "Creating the $SVC_USER user and folders"
id "$SVC_USER" >/dev/null 2>&1 || useradd --system --home-dir "$DATA_DIR" --shell /usr/sbin/nologin "$SVC_USER"
install -d -o "$SVC_USER" -g "$SVC_USER" -m 750 "$DATA_DIR"
install -d -m 750 -g "$SVC_USER" /etc/facegallery

say "Getting the code ($FG_BRANCH)"
if [[ -d $APP_DIR/.git ]]; then
  git -C "$APP_DIR" fetch --depth 1 origin "$FG_BRANCH"
  git -C "$APP_DIR" checkout -q -B "$FG_BRANCH" FETCH_HEAD
  git -C "$APP_DIR" reset -q --hard FETCH_HEAD
else
  git clone -q --depth 1 --branch "$FG_BRANCH" "$FG_REPO" "$APP_DIR"
fi

say "Installing Python packages (first run takes a few minutes)"
[[ -x $APP_DIR/.venv/bin/python ]] || python3 -m venv "$APP_DIR/.venv"
"$APP_DIR/.venv/bin/pip" install -q --upgrade pip wheel
"$APP_DIR/.venv/bin/pip" install -q -r "$APP_DIR/server/requirements.txt"
# insightface pulls in the desktop opencv-python, whose cv2 needs X11/GL libraries a server
# doesn't have (libxcb.so.1 errors). Keep only the headless build.
if "$APP_DIR/.venv/bin/pip" show -q opencv-python >/dev/null 2>&1; then
  "$APP_DIR/.venv/bin/pip" uninstall -q -y opencv-python
  "$APP_DIR/.venv/bin/pip" install -q --force-reinstall --no-deps opencv-python-headless
fi
"$APP_DIR/.venv/bin/python" -c 'import cv2' || die "OpenCV (cv2) does not load; see the error above."

say "Writing settings to $ENV_FILE"
if [[ -z ${ADMIN_PIN:-} ]]; then
  echo "Warning: no ADMIN_PIN, so anyone who can open the server can upload and delete." >&2
fi
umask 027
cat > "$ENV_FILE" <<ENV
DATA_DIR=$DATA_DIR
ADMIN_PIN=${ADMIN_PIN:-}
FG_BRANCH=$FG_BRANCH
FG_PORT=$FG_PORT
ENV
chgrp "$SVC_USER" "$ENV_FILE"
chmod 640 "$ENV_FILE"
umask 022

if [[ $FG_PRELOAD_MODEL == 1 ]]; then
  say "Downloading the face model (~280 MB)"
  (cd "$APP_DIR/server" && runuser -u "$SVC_USER" -- env HOME="$DATA_DIR" "$APP_DIR/.venv/bin/python" -c \
    'from app.faces import InsightFaceEngine as E; E()._load()' >/dev/null) \
    || echo "Model download failed; it will be downloaded on the first upload instead." >&2
  rm -f "$DATA_DIR"/.insightface/models/*.zip   # the unpacked model is all that's needed
fi

say "Setting up the facegallery service on port $FG_PORT"
cat > /etc/systemd/system/facegallery.service <<UNIT
[Unit]
Description=Facegallery photo server
After=network-online.target
Wants=network-online.target

[Service]
User=$SVC_USER
Group=$SVC_USER
Environment=HOME=$DATA_DIR
EnvironmentFile=$ENV_FILE
WorkingDirectory=$APP_DIR/server
# --proxy-headers: behind Cloudflare Tunnel (cloudflared on this machine) the guest's real
# address is used for the PIN lockout instead of 127.0.0.1 for everyone.
ExecStart=$APP_DIR/.venv/bin/uvicorn app.main:create_app --factory --host 0.0.0.0 --port $FG_PORT --proxy-headers --forwarded-allow-ips 127.0.0.1
# Hundreds of guests at once: each open connection and photo being sent needs a file handle
# (the usual limit of 1024 runs out at about 400 guests).
LimitNOFILE=65536
# Lets the service listen on ports below 1024 (e.g. FG_PORT=80) without running as root.
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
Restart=always
RestartSec=3
NoNewPrivileges=true
ProtectSystem=full
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable -q facegallery
systemctl restart facegallery

if [[ -n ${CF_TUNNEL_TOKEN:-} ]]; then
  say "Installing Cloudflare Tunnel (cloudflared)"
  if ! command -v cloudflared >/dev/null; then
    arch=$(dpkg --print-architecture)
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/cloudflared.deb" \
      "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch.deb"
    apt-get install -y -q "$tmp/cloudflared.deb"
    rm -rf "$tmp"
  fi
  # A new token replaces the old tunnel service.
  if [[ -f /etc/systemd/system/cloudflared.service ]]; then
    cloudflared service uninstall >/dev/null 2>&1 || true
  fi
  cloudflared service install "$CF_TUNNEL_TOKEN"
fi

say "Checking the server"
for _ in $(seq 1 30); do
  if curl -fs -o /dev/null "http://127.0.0.1:$FG_PORT/health"; then ok=1; break; fi
  sleep 2
done
if [[ ${ok:-0} == 1 ]]; then
  echo "Facegallery is running on port $FG_PORT."
else
  echo "The server did not answer yet. Look at: journalctl -u facegallery -n 50" >&2
  exit 1
fi
