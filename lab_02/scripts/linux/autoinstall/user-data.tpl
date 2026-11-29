#cloud-config
# Ubuntu Server autoinstall for linux-vm (rendered by scripts/03-linux-vm.ps1).
# The dollar-brace placeholders are filled from config.env, .env and .state/secrets.env.
autoinstall:
  version: 1
  locale: en_US.UTF-8
  keyboard: {layout: us}
  timezone: Asia/Ho_Chi_Minh
  refresh-installer: {update: false}
  network:
    version: 2
    ethernets:
      nic0:
        match: {name: "en*"}
        dhcp4: false
        addresses: [${LINUX_IP}/${LAB_PREFIX}]
        routes: [{to: default, via: ${LAB_GATEWAY}}]
        nameservers: {addresses: [${LAB_DNS}]}
  apt:
    # VMware NAT has no IPv6; and without a timeout one stalled HTTP connection can
    # hang 'apt-get update' (and the whole install) forever.
    conf: |
      Acquire::ForceIPv4 "true";
      Acquire::http::Timeout "30";
      Acquire::Retries "5";
  storage:
    layout: {name: direct}
  identity:
    hostname: linux-vm
    username: ${LINUX_USER}
    password: "${LINUX_PASSWORD_HASH}"
  ssh:
    install-server: true
    allow-pw: true
    authorized-keys:
      - "${LAB_SSH_PUBKEY}"
  packages: [open-vm-tools, nfs-common, open-iscsi, cifs-utils, parted]
  updates: security
  late-commands:
    - "echo '${LINUX_USER} ALL=(ALL) NOPASSWD:ALL' > /target/etc/sudoers.d/90-lab02"
    - chmod 440 /target/etc/sudoers.d/90-lab02
  shutdown: reboot
