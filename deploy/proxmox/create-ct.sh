#!/usr/bin/env bash
# Creates a Proxmox LXC container (CT) that runs the Facegallery server.
# Run it on the Proxmox host as root (Proxmox web UI → your node → Shell):
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/main/deploy/proxmox/create-ct.sh)"
#
# It asks for the admin PIN and an optional Cloudflare Tunnel token, then creates an
# Debian 13 (or Ubuntu 24.04) container, installs the server as a service and prints its address.
# Every setting below can be given as an environment variable in front of the command,
# for example:  CT_RAM=8192 CT_IP=192.168.1.50/24 CT_GW=192.168.1.1 bash -c "$(curl ...)"
set -euo pipefail

CTID=${CTID:-}                       # default: next free ID
CT_HOSTNAME=${CT_HOSTNAME:-facegallery}
CT_TEMPLATE=${CT_TEMPLATE:-}             # template file name; default: Debian 13, Ubuntu 24.04 or Debian 12, whichever is there
CT_CORES=${CT_CORES:-4}              # face detection is CPU work; more cores = faster uploads
CT_RAM=${CT_RAM:-4096}               # MB
CT_SWAP=${CT_SWAP:-1024}             # MB
CT_DISK=${CT_DISK:-32}               # GB: code + Python packages ~3 GB, the rest is for photos
CT_STORAGE=${CT_STORAGE:-}           # default: local-lvm, local-zfs or the first storage that holds CTs
TEMPLATE_STORAGE=${TEMPLATE_STORAGE:-local}
CT_BRIDGE=${CT_BRIDGE:-vmbr0}
CT_IP=${CT_IP:-dhcp}                 # or a fixed address like 192.168.1.50/24 (then set CT_GW)
CT_GW=${CT_GW:-}
CT_VLAN=${CT_VLAN:-}
CT_DNS=${CT_DNS:-}                   # DNS servers, space-separated; default: same as the Proxmox host
CT_PASSWORD=${CT_PASSWORD:-}         # root password for the CT console; default: random, printed at the end
FG_BRANCH=${FG_BRANCH:-main}
FG_PORT=${FG_PORT:-8000}
FG_REPO=${FG_REPO:-https://github.com/gurunave/facegallery.git}
RAW_BASE=${RAW_BASE:-https://raw.githubusercontent.com/gurunave/facegallery/$FG_BRANCH/deploy/proxmox}
# ADMIN_PIN and CF_TUNNEL_TOKEN are asked for when not set (leave the token empty to skip).

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }

# random <length> <characters>  (no pipes into head: with pipefail, SIGPIPE would stop the script)
random() {
  local out=""
  while (( ${#out} < $1 )); do out+=$(head -c 64 /dev/urandom | LC_ALL=C tr -dc "$2"); done
  printf '%s' "${out:0:$1}"
}

[[ $EUID -eq 0 ]] || die "run this as root on the Proxmox host."
{ command -v pct && command -v pveam; } >/dev/null || die "pct not found: run this on the Proxmox host, not inside a VM or CT."

# --- Questions ---------------------------------------------------------------
if [[ -z ${ADMIN_PIN+x} ]]; then
  if [[ -t 0 ]]; then
    read -rsp "Admin PIN for uploads and the admin page (empty = make one up): " ADMIN_PIN; echo
  fi
  ADMIN_PIN=${ADMIN_PIN:-$(random 6 '0-9')}
fi
if [[ -z ${CF_TUNNEL_TOKEN+x} ]]; then
  CF_TUNNEL_TOKEN=""
  if [[ -t 0 ]]; then
    read -rsp "Cloudflare Tunnel token (empty = skip, add it later): " CF_TUNNEL_TOKEN; echo
  fi
fi
if [[ $ADMIN_PIN =~ [[:space:]\"\'\\\$\`] ]]; then
  die "the admin PIN can't contain spaces, quotes, backslashes, \$ or backticks."
fi
CF_TUNNEL_TOKEN=${CF_TUNNEL_TOKEN// /}
# The dashboard shows "cloudflared service install <token>"; accept a pasted command too.
CF_TUNNEL_TOKEN=${CF_TUNNEL_TOKEN##*install}
if [[ -z $CT_PASSWORD ]]; then
  CT_PASSWORD=$(random 16 'A-Za-z0-9')
  PRINT_PASSWORD=1
fi

# --- Container settings ------------------------------------------------------
CTID=${CTID:-$(pvesh get /cluster/nextid)}
pct status "$CTID" >/dev/null 2>&1 && die "CT $CTID already exists. Pick another with CTID=..."

if [[ -z $CT_STORAGE ]]; then
  storages=$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" {print $1}')
  for s in local-lvm local-zfs; do
    grep -qx "$s" <<<"$storages" && { CT_STORAGE=$s; break; }
  done
  CT_STORAGE=${CT_STORAGE:-$(head -n1 <<<"$storages")}
  [[ -n $CT_STORAGE ]] || die "no storage for containers found. Set CT_STORAGE=..."
fi

# Template: CT_TEMPLATE if given, else one already downloaded, else download one.
# Preference: Debian 13, Ubuntu 24.04, Debian 12 (all have Python 3.11+).
say "Choosing the container template"
prefs=('debian-13-standard_' 'ubuntu-24\.04-standard_' 'debian-12-standard_')
tpl_re='_amd64\.tar\.(zst|gz|xz)$'
local_tpls=$(pveam list "$TEMPLATE_STORAGE" 2>/dev/null | awk 'NR>1 {sub(/^.*vztmpl\//, "", $1); print $1}')
TEMPLATE=${CT_TEMPLATE:-}
if [[ -z $TEMPLATE ]]; then
  for p in "${prefs[@]}"; do
    TEMPLATE=$(grep -E "^$p.*$tpl_re" <<<"$local_tpls" | sort -V | tail -n1 || true)
    [[ -n $TEMPLATE ]] && break
  done
fi
if [[ -z $TEMPLATE ]]; then
  pveam update >/dev/null || echo "Warning: could not refresh the template list; using the cached one." >&2
  available=$(pveam available --section system | awk '{print $2}')
  for p in "${prefs[@]}"; do
    TEMPLATE=$(grep -E "^$p.*$tpl_re" <<<"$available" | sort -V | tail -n1 || true)
    [[ -n $TEMPLATE ]] && break
  done
  [[ -n $TEMPLATE ]] || die "no Debian 13, Ubuntu 24.04 or Debian 12 template found. Set CT_TEMPLATE=<file name>."
fi
if ! grep -qxF "$TEMPLATE" <<<"$local_tpls"; then
  say "Downloading $TEMPLATE to $TEMPLATE_STORAGE"
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi
case $TEMPLATE in
  ubuntu-*) CT_OSTYPE=ubuntu ;;
  *) CT_OSTYPE=debian ;;
esac
echo "Using $TEMPLATE"

net="name=eth0,bridge=$CT_BRIDGE,ip=$CT_IP"
[[ -n $CT_GW ]] && net+=",gw=$CT_GW"
[[ -n $CT_VLAN ]] && net+=",tag=$CT_VLAN"
[[ $CT_IP == dhcp ]] && net+=",ip6=auto"

say "Creating CT $CTID ($CT_HOSTNAME): $CT_CORES cores, ${CT_RAM} MB RAM, ${CT_DISK} GB on $CT_STORAGE"
pct create "$CTID" "$TEMPLATE_STORAGE:vztmpl/$TEMPLATE" \
  --hostname "$CT_HOSTNAME" \
  --ostype "$CT_OSTYPE" \
  --cores "$CT_CORES" \
  --memory "$CT_RAM" \
  --swap "$CT_SWAP" \
  --rootfs "$CT_STORAGE:$CT_DISK" \
  --net0 "$net" \
  --unprivileged 1 \
  --features nesting=1 \
  --onboot 1 \
  ${CT_DNS:+--nameserver "$CT_DNS"} \
  --description "Facegallery photo server (port $FG_PORT). Update: pct exec $CTID -- bash /opt/facegallery/deploy/proxmox/install.sh" \
  --password "$CT_PASSWORD" >/dev/null

pct start "$CTID"

say "Waiting for the CT's network"
for _ in $(seq 1 60); do
  pct exec "$CTID" -- getent hosts github.com >/dev/null 2>&1 && { online=1; break; }
  sleep 2
done
[[ ${online:-0} == 1 ]] || die "CT $CTID has no internet access. Check the bridge/IP settings (pct config $CTID)."

say "Installing Facegallery inside the CT (5-10 minutes)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)
if [[ -f $script_dir/install.sh ]]; then
  cp "$script_dir/install.sh" "$tmp/install.sh"
else
  curl -fsSL -o "$tmp/install.sh" "$RAW_BASE/install.sh" || die "could not download install.sh from $RAW_BASE"
fi
{
  printf 'FG_REPO=%q\n' "$FG_REPO"
  printf 'FG_BRANCH=%q\n' "$FG_BRANCH"
  printf 'FG_PORT=%q\n' "$FG_PORT"
  printf 'ADMIN_PIN=%q\n' "$ADMIN_PIN"
  printf 'CF_TUNNEL_TOKEN=%q\n' "$CF_TUNNEL_TOKEN"
} > "$tmp/install.env"
pct push "$CTID" "$tmp/install.env" /root/facegallery-install.env --perms 600
pct push "$CTID" "$tmp/install.sh" /root/facegallery-install.sh --perms 700
pct exec "$CTID" -- bash /root/facegallery-install.sh
pct exec "$CTID" -- rm -f /root/facegallery-install.sh

ip=$(pct exec "$CTID" -- hostname -I 2>/dev/null | awk '{print $1}')
cat <<DONE

$(printf '\033[1;32m')Facegallery is running in CT $CTID.$(printf '\033[0m')

  Gallery:      http://${ip:-<CT address>}:$FG_PORT/
  Live screen:  http://${ip:-<CT address>}:$FG_PORT/live
  Admin page:   http://${ip:-<CT address>}:$FG_PORT/admin
  Admin PIN:    $ADMIN_PIN
DONE
[[ ${PRINT_PASSWORD:-0} == 1 ]] && echo "  CT root password: $CT_PASSWORD   (or use: pct enter $CTID)"
if [[ -n $CF_TUNNEL_TOKEN ]]; then
  echo "  Cloudflare Tunnel: installed. In the tunnel's Public hostname, use service HTTP and URL localhost:$FG_PORT"
else
  echo "  Cloudflare Tunnel: skipped. To add it later: pct exec $CTID -- env CF_TUNNEL_TOKEN=<token> bash /opt/facegallery/deploy/proxmox/install.sh"
fi
echo "  Update later:  pct exec $CTID -- bash /opt/facegallery/deploy/proxmox/install.sh"
echo
