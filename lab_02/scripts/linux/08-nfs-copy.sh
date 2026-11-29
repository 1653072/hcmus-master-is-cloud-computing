#!/usr/bin/env bash
# Mount the group's NFS share from TrueNAS and copy a file into it.
#   sudo bash 08-nfs-copy.sh [file]             default: a generated evidence file
#   sudo bash 08-nfs-copy.sh --persist [file]   also add the mount to /etc/fstab
. "$(dirname "$0")/common.sh"
need_root "$@"
persist=0
if [ "${1:-}" = "--persist" ]; then persist=1; shift; fi

log "Exports on $TRUENAS_IP"
showmount -e "$TRUENAS_IP" | sed 's/^/    /' >&2 || die "cannot reach the NFS service on $TRUENAS_IP"

log "Mounting $TRUENAS_IP:$NFS_PATH on $NFS_MOUNT"
mkdir -p "$NFS_MOUNT"
if ! mountpoint -q "$NFS_MOUNT"; then
  mount -t nfs -o vers=4 "$TRUENAS_IP:$NFS_PATH" "$NFS_MOUNT" \
    || mount -t nfs "$TRUENAS_IP:$NFS_PATH" "$NFS_MOUNT"
fi
findmnt -no SOURCE,FSTYPE,OPTIONS "$NFS_MOUNT" | sed 's/^/    /' >&2
if [ "$persist" = 1 ] && ! grep -q " $NFS_MOUNT " /etc/fstab; then
  echo "$TRUENAS_IP:$NFS_PATH $NFS_MOUNT nfs defaults,_netdev 0 0" >> /etc/fstab
  ok "added to /etc/fstab"
fi

src="${1:-}"
if [ -z "$src" ]; then
  src="/tmp/from-linux-$(hostname)-$(date +%Y%m%d-%H%M%S).txt"
  {
    echo "Lab 02 - group $GROUP_NO - NFS share"
    echo "Copied from Linux VM $(hostname) ($(hostname -I))"
    echo "Time: $(date -Is)"
    echo "Kernel: $(uname -sr)"
  } > "$src"
fi
log "Copying $src"
cp -v "$src" "$NFS_MOUNT/" >&2
sync
ls -l "$NFS_MOUNT" | sed 's/^/    /' >&2
ok "file is on TrueNAS at $NFS_PATH/$(basename "$src")"
