#!/usr/bin/env bash
# Prepare the Linux VM (Ubuntu Server 22.04/24.04) for lab 02:
#   - OpenSSH server (the Windows VM connects to it), started on boot
#   - NFS, iSCSI and SMB client tools
#   - optional static IP on the lab network:  sudo bash 05-setup-linux-vm.sh --static
. "$(dirname "$0")/common.sh"
need_root "$@"

log "Installing packages"
pkgs="openssh-server nfs-common open-iscsi cifs-utils parted"
missing=""
for p in $pkgs; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || missing="$missing $p"
done
if [ -z "$missing" ]; then
  ok "already installed: $pkgs"
else
  export DEBIAN_FRONTEND=noninteractive
  # Right after boot unattended-upgrades holds the dpkg lock: wait for it instead of failing.
  apt-get -o DPkg::Lock::Timeout=600 update -qq
  apt-get -o DPkg::Lock::Timeout=600 install -y -qq $missing >/dev/null
  ok "installed:$missing"
fi

log "SSH server"
systemctl enable --now ssh >/dev/null 2>&1 || systemctl enable --now sshd
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  ufw allow OpenSSH >/dev/null
  ok "ufw: allow OpenSSH"
fi
ok "ssh: $(systemctl is-active ssh 2>/dev/null || systemctl is-active sshd), listening on :22"
systemctl enable --now iscsid >/dev/null 2>&1 || true

if [ "${1:-}" = "--static" ]; then
  ip_addr="${LINUX_IP:-192.168.50.31}/${LAB_PREFIX:-24}"
  log "Static IP $ip_addr"
  nic=$(ip -o -4 route show to default | awk '{print $5; exit}')
  [ -n "$nic" ] || nic=$(ip -o link | awk -F': ' '$2 != "lo" {print $2; exit}')
  # Move the installer's DHCP config aside, then write ours.
  for f in /etc/netplan/*.yaml; do
    [ -e "$f" ] && [ "$f" != /etc/netplan/60-lab02.yaml ] && mv "$f" "$f.bak"
  done
  cat > /etc/netplan/60-lab02.yaml <<YAML
network:
  version: 2
  ethernets:
    $nic:
      dhcp4: false
      addresses: [$ip_addr]
      routes: [{to: default, via: ${LAB_GATEWAY:-192.168.50.2}}]
      nameservers: {addresses: [${LAB_DNS:-192.168.50.2}]}
YAML
  chmod 600 /etc/netplan/60-lab02.yaml
  netplan apply
  ok "$nic = $ip_addr"
fi

log "Summary"
ip -4 -o addr show scope global | awk '{print "    " $2 "  " $4}' >&2
printf '    SSH host key: ' >&2
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub >&2
if ping -c1 -W2 "$TRUENAS_IP" >/dev/null 2>&1; then
  ok "TrueNAS $TRUENAS_IP reachable"
else
  warn "TrueNAS $TRUENAS_IP not reachable yet"
fi
