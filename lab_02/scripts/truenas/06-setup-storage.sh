#!/usr/bin/env bash
# Configure TrueNAS SCALE for lab 02 through its middleware client (midclt):
#   1. RAID pool over the 5 data disks (RAIDZ1 on 4 disks + 1 hot spare by default)
#   2. Datasets  /mnt/<pool>/<dataset>/<group>_smb  and  .../<group>_nfs
#   3. SMB user + SMB share  <group>_smb
#   4. NFS share  (export of .../<group>_nfs to the lab network)
#   5. zvol <group>_block + iSCSI portal, initiator group, target, extent, LUN 0
#   6. Enable and start the SMB, NFS and iSCSI services
#
# Run it ON the TrueNAS VM as root, next to config.env:
#   sudo bash 06-setup-storage.sh            (from System > Shell or SSH)
# or from the Windows host:  scripts\host\Invoke-TrueNasSetup.ps1
#
# Safe to run again: every object that already exists is left as it is.
# Tested against the TrueNAS SCALE 25.x middleware API (midclt call ...).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for f in "$HERE/.env" "$HERE/../../.env" "$HERE/config.env" "$HERE/../../config.env"; do
  # KEY=VALUE lines only; the first value seen wins (environment > .env > config.env).
  [ -f "$f" ] || continue
  while IFS='=' read -r k v; do
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    if [ -z "${!k+x}" ]; then export "$k=$v"; fi
  done < <(sed -e 's/\r$//' -e 's/[[:space:]]*#.*$//' "$f")
done

GROUP_NO="${GROUP_NO:?set GROUP_NO in config.env}"
POOL_NAME="${POOL_NAME:-tank}"
DATASET_NAME="${DATASET_NAME:-lab02}"
RAID_TYPE="${RAID_TYPE:-RAIDZ1}"
SPARE_DISKS="${SPARE_DISKS:-1}"
ZVOL_SIZE_GB="${ZVOL_SIZE_GB:-10}"
SMB_USER="${SMB_USER:-labuser}"
NFS_NETWORK="${NFS_NETWORK:-192.168.50.0/24}"

BASE="$POOL_NAME/$DATASET_NAME"
SMB_DS="$BASE/${GROUP_NO}_smb"
NFS_DS="$BASE/${GROUP_NO}_nfs"
ZVOL_DS="$BASE/${GROUP_NO}_block"
SMB_SHARE="${GROUP_NO}_smb"
ISCSI_NAME="${GROUP_NO}_block"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m  !\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m  ✗\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Run as root: sudo bash $0"
command -v midclt >/dev/null || die "midclt not found: run this on the TrueNAS VM"

mc()  { midclt call "$@"; }
# Job progress bars go to a file; it is shown only if the job fails.
job() { midclt call --job "$@" >/dev/null 2>/tmp/lab02-job.err || { cat /tmp/lab02-job.err >&2; return 1; }; }
# py <python-expression over d=json(stdin)>
py()  { python3 -c "import json,sys; d=json.load(sys.stdin); $1"; }
# first <method> <filters-json> [field]: print field (default id) of the first match, or nothing
first() { mc "$1" "$2" | py "print(d[0]['${3:-id}'] if d else '')"; }

# ------------------------------------------------------------------ 1. pool ---
log "Pool $POOL_NAME ($RAID_TYPE, $SPARE_DISKS spare)"
if [ -n "$(first pool.query "[[\"name\",\"=\",\"$POOL_NAME\"]]")" ]; then
  ok "pool $POOL_NAME already exists"
else
  # Unused disks = every disk not in the boot pool or another pool.
  disks=$(mc disk.get_unused 2>/dev/null | py "print(' '.join(sorted(x['name'] for x in d)))" \
       || mc disk.details | py "print(' '.join(sorted(x['name'] for x in d['unused'])))")
  read -r -a disks <<<"$disks"
  [ "${#disks[@]}" -ge 2 ] || die "need at least 2 unused disks, found: ${disks[*]:-none}"
  ok "unused disks: ${disks[*]}"
  topology=$(RAID_TYPE="$RAID_TYPE" SPARES="$SPARE_DISKS" python3 - "${disks[@]}" <<'PY'
import json, os, sys
disks, raid, spares = sys.argv[1:], os.environ["RAID_TYPE"].upper(), int(os.environ["SPARES"])
data, spare = (disks[:-spares], disks[-spares:]) if spares else (disks, [])
need = {"STRIPE": 1, "MIRROR": 2, "RAIDZ1": 3, "RAIDZ2": 4, "RAIDZ3": 5}
if raid not in need: sys.exit(f"unknown RAID_TYPE {raid}")
if len(data) < need[raid]: sys.exit(f"{raid} needs {need[raid]} data disks, have {len(data)}")
if raid == "MIRROR":   # pairs of mirrors (RAID 10 style); an odd disk out becomes a spare
    if len(data) % 2: spare.append(data.pop())
    vdevs = [{"type": "MIRROR", "disks": data[i:i + 2]} for i in range(0, len(data), 2)]
else:
    vdevs = [{"type": raid, "disks": data}]
topo = {"data": vdevs}
if spare: topo["spares"] = spare
print(json.dumps(topo))
PY
)
  ok "topology: $topology"
  job pool.create "{\"name\":\"$POOL_NAME\",\"topology\":$topology}"
  ok "pool $POOL_NAME created"
fi

# -------------------------------------------------------------- 2. datasets ---
ds_create() { # name json-extra
  if [ -n "$(first pool.dataset.query "[[\"id\",\"=\",\"$1\"]]")" ]; then
    ok "dataset $1 already exists"
  else
    mc pool.dataset.create "{\"name\":\"$1\"${2:+,$2}}" >/dev/null
    ok "dataset $1 created"
  fi
}
log "Datasets under /mnt/$BASE"
ds_create "$BASE"
ds_create "$SMB_DS" '"share_type":"SMB"'
ds_create "$NFS_DS" '"share_type":"GENERIC"'
ds_create "$ZVOL_DS" "\"type\":\"VOLUME\",\"volsize\":$((ZVOL_SIZE_GB * 1024 * 1024 * 1024)),\"volblocksize\":\"16K\",\"sparse\":true"

# ---------------------------------------------------------------- 3. SMB ---
log "SMB user $SMB_USER and share $SMB_SHARE"
if [ -n "$(first user.query "[[\"username\",\"=\",\"$SMB_USER\"]]")" ]; then
  ok "user $SMB_USER already exists"
else
  if [ -z "${SMB_PASSWORD:-}" ]; then
    read -r -s -p "Password for SMB user $SMB_USER: " SMB_PASSWORD; echo >&2
  fi
  pw_json=$(printf '%s' "$SMB_PASSWORD" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')
  mc user.create "{\"username\":\"$SMB_USER\",\"full_name\":\"Lab 02 SMB user\",\"password\":$pw_json,\"group_create\":true,\"smb\":true}" >/dev/null
  ok "user $SMB_USER created"
fi
chown "$SMB_USER:$SMB_USER" "/mnt/$SMB_DS"
ok "owner of /mnt/$SMB_DS = $SMB_USER"
if [ -n "$(first sharing.smb.query "[[\"name\",\"=\",\"$SMB_SHARE\"]]")" ]; then
  ok "SMB share $SMB_SHARE already exists"
else
  mc sharing.smb.create "{\"path\":\"/mnt/$SMB_DS\",\"name\":\"$SMB_SHARE\",\"comment\":\"Lab 02 group $GROUP_NO\"}" >/dev/null
  ok "SMB share \\\\$(hostname)\\$SMB_SHARE -> /mnt/$SMB_DS"
fi

# ---------------------------------------------------------------- 4. NFS ---
log "NFS export /mnt/$NFS_DS to $NFS_NETWORK"
chmod 0777 "/mnt/$NFS_DS"     # lab only: any client UID may write
if [ -n "$(first sharing.nfs.query "[[\"path\",\"=\",\"/mnt/$NFS_DS\"]]")" ]; then
  ok "NFS share already exists"
else
  mc sharing.nfs.create "{\"path\":\"/mnt/$NFS_DS\",\"networks\":[\"$NFS_NETWORK\"],\"maproot_user\":\"root\",\"maproot_group\":\"root\",\"comment\":\"Lab 02 group $GROUP_NO\"}" >/dev/null
  ok "NFS share /mnt/$NFS_DS"
fi

# -------------------------------------------------------------- 5. iSCSI ---
log "iSCSI target $ISCSI_NAME (zvol $ZVOL_DS)"
portal=$(first iscsi.portal.query '[["comment","=","lab02"]]')
[ -n "$portal" ] || portal=$(mc iscsi.portal.create '{"listen":[{"ip":"0.0.0.0"}],"comment":"lab02"}' | py "print(d['id'])")
ok "portal id $portal (0.0.0.0:3260)"
igroup=$(first iscsi.initiator.query '[["comment","=","lab02"]]')
[ -n "$igroup" ] || igroup=$(mc iscsi.initiator.create '{"initiators":[],"comment":"lab02"}' | py "print(d['id'])")
ok "initiator group id $igroup (allow all initiators)"

target=$(first iscsi.target.query "[[\"alias\",\"=\",\"$ISCSI_NAME\"]]")
if [ -z "$target" ]; then
  groups="[{\"portal\":$portal,\"initiator\":$igroup,\"authmethod\":\"NONE\"}]"
  # IQN names only allow a-z 0-9 . - : ; if '_' is rejected, use '-' and keep the
  # required name as the alias.
  target=$( { mc iscsi.target.create "{\"name\":\"$ISCSI_NAME\",\"alias\":\"$ISCSI_NAME\",\"groups\":$groups}" | py "print(d['id'])"; } 2>/dev/null) \
    || { warn "target name '$ISCSI_NAME' rejected (IQN rules); using '${ISCSI_NAME//_/-}' with alias '$ISCSI_NAME'"
         target=$(mc iscsi.target.create "{\"name\":\"${ISCSI_NAME//_/-}\",\"alias\":\"$ISCSI_NAME\",\"groups\":$groups}" | py "print(d['id'])"); }
fi
tname=$(first iscsi.target.query "[[\"id\",\"=\",$target]]" name)
basename=$(mc iscsi.global.config | py "print(d['basename'])")
ok "target id $target  IQN $basename:$tname"

extent=$(first iscsi.extent.query "[[\"name\",\"=\",\"$ISCSI_NAME\"]]")
[ -n "$extent" ] || extent=$(mc iscsi.extent.create "{\"name\":\"$ISCSI_NAME\",\"type\":\"DISK\",\"disk\":\"zvol/$ZVOL_DS\"}" | py "print(d['id'])")
ok "extent id $extent (zvol/$ZVOL_DS)"
if [ -z "$(first iscsi.targetextent.query "[[\"target\",\"=\",$target],[\"extent\",\"=\",$extent]]")" ]; then
  mc iscsi.targetextent.create "{\"target\":$target,\"extent\":$extent,\"lunid\":0}" >/dev/null
fi
ok "LUN 0 = $ISCSI_NAME"

# ------------------------------------------------------------ 6. services ---
log "Services"
for svc in cifs nfs iscsitarget; do
  id=$(first service.query "[[\"service\",\"=\",\"$svc\"]]")
  mc service.update "$id" '{"enable":true}' >/dev/null
  if [ "$(first service.query "[[\"service\",\"=\",\"$svc\"]]" state)" != RUNNING ]; then
    midclt call --job service.control START "$svc" >/dev/null 2>&1 || mc service.start "$svc" >/dev/null
  fi
  ok "$svc: $(first service.query "[[\"service\",\"=\",\"$svc\"]]" state), start on boot"
done

# --------------------------------------------------------------- summary ---
ip=$(hostname -I 2>/dev/null | awk '{print $1}')
log "Summary"
zpool status "$POOL_NAME" | sed 's/^/    /' >&2
zfs list -r -o name,type,used,avail,mountpoint "$BASE" | sed 's/^/    /' >&2
cat >&2 <<EOF

  SMB   : \\\\${ip:-<truenas-ip>}\\$SMB_SHARE        (user $SMB_USER)  -> /mnt/$SMB_DS
  NFS   : ${ip:-<truenas-ip>}:/mnt/$NFS_DS        (clients $NFS_NETWORK)
  iSCSI : portal ${ip:-<truenas-ip>}:3260  target $basename:$tname  LUN 0 = $ISCSI_NAME
EOF
