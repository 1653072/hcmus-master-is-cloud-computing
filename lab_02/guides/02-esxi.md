# 2. ESXi hypervisor (nested on Workstation)

Book reference: *Mastering VMware vSphere 6.7*, Chapter 2 (ESXi architecture,
installation, DCUI, Host Client) and Chapter 5 (vSwitches, port groups).

## 2.1 Create the ESXi VM

```powershell
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role esxi
```

This writes `vms\lab02-esxi\lab02-esxi.vmx` with:

| Setting | Value |
|---|---|
| Guest OS | VMware ESXi 8 (`vmkernel8`), UEFI |
| CPU / RAM | 4 vCPU, 16 GB, **Virtualize Intel VT-x/EPT** on (`vhv.enable = TRUE`) |
| Disk | 160 GB thin, PVSCSI controller (becomes `datastore1`) |
| NIC | vmxnet3 on VMnet8 |
| CD | `VMware-VMvisor-Installer-8.0U3e-24677879.x86_64.iso` |

(Equivalent by hand: *File → New Virtual Machine → Typical → installer disc
image = ESXi ISO*, then in *VM Settings → Processors* tick *Virtualize Intel
VT-x/EPT or AMD-V/RVI*, and set memory 16 GB, 4 CPUs, disk 160 GB.)

## 2.2 Install ESXi

1. The VM boots the installer. Wait for *Welcome to the VMware ESXi 8.0.3
   Installation* → **Enter** → **F11** (accept EULA).
2. Select the 160 GB disk → **Enter**. Keyboard: US Default.
3. Root password (≥ 8 chars, upper/lower/digit/symbol). Write it in the
   team's password manager, not in this repository.
4. Warnings such as *"CPU may not be supported in future releases"* are fine
   → **F11** Install.
   - If the installer stops with *"CPU_SUPPORT ERROR"*: reboot, press
     **Shift + O** at the boot prompt and append `allowLegacyCPU=true`.
5. *Installation complete* → disconnect the CD (*VM → Removable Devices →
   CD/DVD → Disconnect*) → **Enter** to reboot.

## 2.3 Management network (DCUI)

In the yellow/grey console (DCUI): **F2** → log in as root →
*Configure Management Network*:

- *IPv4 Configuration* → *Set static IPv4 address*: `192.168.244.10`,
  mask `255.255.255.0`, gateway `192.168.244.2`.
- *DNS Configuration*: primary `192.168.244.2`, hostname `esxi01`.
- *IPv6 Configuration*: disable (optional, needs reboot).
- **Esc** → **Y** to apply. *Test Management Network* should ping the gateway.

Optional but handy: *Troubleshooting Options → Enable SSH* (for `esxcli`).

## 2.4 Host Client and the network

Open `https://192.168.244.10/ui` on the host (accept the self-signed
certificate), log in as root.

1. **Network → Virtual switches → vSwitch0**: uplink `vmnic0`, port groups
   *Management Network* (VMkernel `vmk0` = 192.168.244.10) and **VM Network**.
   This is the single lab network inside the hypervisor.
2. **Edit settings → Security**: set *Promiscuous mode*, *MAC address
   changes* and *Forged transmits* to **Accept**. Nested VMs have their own MAC
   addresses behind the ESXi VM's one virtual NIC; without this their traffic
   may be dropped.
3. **Host → Manage → System → Time & date**: NTP `pool.ntp.org` (optional).

## 2.5 Upload the guest ISOs

**Storage → datastore1 → Datastore browser → Create directory** `iso` →
**Upload** the Ubuntu Server ISO and the Windows ISO.

## Checkpoint

- `https://192.168.244.10/ui` works; *Host → Hardware* shows 4 CPUs, 16 GB.
- vSwitch0 has `vmnic0` up (link 10000 Mbps) and the VM Network port group.
- `datastore1` (~150 GB) contains `iso/`.

## Evidence

- `images/esxi-dcui.png`: DCUI screen with 192.168.244.10.
- `images/esxi-host-client.png`: Host Client home (version 8.0.3, CPU, memory).
- `images/esxi-vswitch.png`: vSwitch0 topology diagram (Networking → vSwitch0).
- `images/esxi-datastore.png`: datastore1 with the ISOs.
