#!/usr/bin/env bash
# Use the group's iSCSI LUN from the Linux VM: discover, log in, initialise the
# disk (GPT + ext4) if it is blank, mount it, and copy a file onto it.
#   sudo bash 09-iscsi-copy.sh [file]
#   sudo bash 09-iscsi-copy.sh --logout     unmount and log out of the target
# Only ONE machine may use the LUN at a time (ext4 and NTFS are not cluster file
# systems): log out on Windows before using it here, and vice versa.
. "$(dirname "$0")/common.sh"
need_root "$@"

log "Discovering targets on $TRUENAS_IP:3260"
targets=$(iscsiadm -m discovery -t sendtargets -p "$TRUENAS_IP:3260") || die "no iSCSI service on $TRUENAS_IP"
echo "$targets" | sed 's/^/    /' >&2
iqn=$(echo "$targets" | awk '{print $2}' | grep -E ":${GROUP_NO}[-_]block$" | head -n1 || true)
[ -n "$iqn" ] || die "no target named ${GROUP_NO}_block / ${GROUP_NO}-block"
ok "target $iqn"

if [ "${1:-}" = "--logout" ]; then
  umount "$ISCSI_MOUNT" 2>/dev/null || true
  iscsiadm -m node -T "$iqn" -p "$TRUENAS_IP:3260" --logout || true
  ok "logged out"
  exit 0
fi

if ! iscsiadm -m session 2>/dev/null | grep -q "$iqn"; then
  iscsiadm -m node -T "$iqn" -p "$TRUENAS_IP:3260" --login >&2
fi
link="/dev/disk/by-path/ip-$TRUENAS_IP:3260-iscsi-$iqn-lun-0"
for _ in $(seq 20); do [ -e "$link" ] && break; sleep 1; done
[ -e "$link" ] || die "LUN 0 did not appear ($link)"
disk=$(readlink -f "$link")
ok "LUN 0 = $disk ($(lsblk -dno SIZE "$disk"))"

part="${disk}1"
if [ "$(blkid -o value -s TYPE "$part" 2>/dev/null)" != ext4 ]; then
  if [ -n "$(blkid -o value -s PTTYPE "$disk" 2>/dev/null)" ] && [ "${FORCE:-0}" != 1 ]; then
    die "$disk already has a partition table without ext4 on partition 1 (used by Windows?). Re-run with FORCE=1 to wipe it."
  fi
  log "Initialising $disk: GPT, one partition, ext4"
  wipefs -a "$disk" >/dev/null
  parted -s "$disk" mklabel gpt mkpart primary ext4 1MiB 100%
  partprobe "$disk"
  udevadm settle
  mkfs.ext4 -q -L "${GROUP_NO}_block" "$part"
  ok "formatted $part"
fi

mkdir -p "$ISCSI_MOUNT"
mountpoint -q "$ISCSI_MOUNT" || mount "$part" "$ISCSI_MOUNT"
df -hT "$ISCSI_MOUNT" | sed 's/^/    /' >&2

src="${1:-}"
if [ -z "$src" ]; then
  src="/tmp/iscsi-from-linux-$(hostname)-$(date +%Y%m%d-%H%M%S).txt"
  {
    echo "Lab 02 - group $GROUP_NO - iSCSI block device"
    echo "Written by $(hostname) to $disk ($iqn)"
    echo "Time: $(date -Is)"
  } > "$src"
fi
log "Copying $src"
cp -v "$src" "$ISCSI_MOUNT/" >&2
sync
ls -l "$ISCSI_MOUNT" | sed 's/^/    /' >&2
ok "file written to the iSCSI LUN (zvol ${GROUP_NO}_block on TrueNAS)"
