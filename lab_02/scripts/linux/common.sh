# shellcheck shell=bash
# Shared helpers for the scripts that run on the Linux VM. Source this file; do not execute it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Settings: environment > .env > config.env (looked up next to the script, then in lab_02/).
for f in "$HERE/.env" "$HERE/../../.env" "$HERE/config.env" "$HERE/../../config.env"; do
  [ -f "$f" ] || continue
  while IFS='=' read -r k v; do
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    if [ -z "${!k+x}" ]; then export "$k=$v"; fi
  done < <(sed -e 's/\r$//' -e 's/[[:space:]]*#.*$//' "$f")
done

: "${GROUP_NO:?set GROUP_NO in config.env}"
TRUENAS_IP="${TRUENAS_IP:-192.168.50.20}"
POOL_NAME="${POOL_NAME:-tank}"
DATASET_NAME="${DATASET_NAME:-lab02}"
NFS_PATH="/mnt/$POOL_NAME/$DATASET_NAME/${GROUP_NO}_nfs"
NFS_MOUNT="${NFS_MOUNT:-/mnt/nfs}"
ISCSI_MOUNT="${ISCSI_MOUNT:-/mnt/iscsi}"
ISCSI_NAME="${GROUP_NO}_block"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m  !\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "Run as root: sudo bash $0 $*"; }
