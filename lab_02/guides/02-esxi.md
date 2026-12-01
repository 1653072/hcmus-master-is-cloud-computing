# 2. ESXi hypervisor (nested on Workstation)

Book reference: *Mastering VMware vSphere 6.7*, Chapter 2 (ESXi architecture,
installation, DCUI, Host Client) and Chapter 5 (vSwitches, port groups).

Automated: `scripts\11-esxi-hypervisor.ps1` does everything in this guide
(installer and DCUI driven over VNC, the rest with `esxcli` over SSH). The
sections below are the same steps by hand, in the console and the Host Client.

## 2.1 Create the ESXi VM

```powershell
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role esxi
# Windows host with Hyper-V / VBS on (00-host-check.ps1 warns about it):
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role esxi -NoNestedHv
```

With Hyper-V / VBS on, Workstation refuses to power on a VM that has
*Virtualize Intel VT-x/EPT* ticked (vmware.log: `Module 'ULM' power on failed`).
`-NoNestedHv` leaves it off: ESXi then installs and runs with its Host Client,
virtual switches and datastores, but cannot power on VMs of its own.

This writes `vms\lab02-esxi\lab02-esxi.vmx` with:

| Setting | Value |
|---|---|
| Guest OS | VMware ESXi 8 (`vmkernel8`), UEFI |
| CPU / RAM | 4 vCPU, 16 GB (`ESXI_MEMORY_MB`), **Virtualize Intel VT-x/EPT** on (`vhv.enable = TRUE`) unless `-NoNestedHv` |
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
   → **F11** Install. Without nested VT-x the warning is
   *"HARDWARE_VIRTUALIZATION WARNING: Hardware Virtualization is not a feature
   of the CPU, or is not enabled in the BIOS"* → **Enter**, then **F11**.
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

*Troubleshooting Options → Enable SSH* (for `esxcli`; the scripts need it).

> **Free ESXi licence.** The 8.0U3e ISO installs with the free "vSphere 8
> Hypervisor" licence. It makes the vSphere API read-only (PowerCLI and pyVmomi
> get *"Current license or ESXi version prohibits execution of the requested
> operation"*). The Host Client, `esxcli` and `vim-cmd` are not limited.
> ESXi's sshd runs in FIPS mode and does not accept ED25519 keys: use ECDSA or RSA.

## 2.4 Host Client and the network

Open `https://192.168.244.10/ui` on the host (accept the self-signed
certificate), log in as root.

1. **Networking → Virtual switches → vSwitch0**: uplink `vmnic0`, port groups
   *Management Network* (VMkernel `vmk0` = 192.168.244.10) and *VM Network*.
   The topology diagram on this page shows how they connect.
2. **Edit settings → Security**: set *Promiscuous mode*, *MAC address
   changes* and *Forged transmits* to **Accept**. Nested VMs have their own MAC
   addresses behind the ESXi VM's one virtual NIC; without this their traffic
   may be dropped.
3. **Networking → Port groups → Add port group**: name `Lab02-Network`, VLAN 0,
   virtual switch `vSwitch0`. This is the lab network inside the hypervisor;
   the VMs' network adapters connect to it.
4. **Host → Manage → System → Time & date**: NTP `pool.ntp.org` (optional).

The same from the ESXi shell:

```sh
esxcli system hostname set --host esxi01
esxcli network vswitch standard policy security set -v vSwitch0 \
    --allow-promiscuous true --allow-mac-change true --allow-forged-transmits true
esxcli network vswitch standard portgroup add -p Lab02-Network -v vSwitch0
esxcli network vswitch standard list
```

## 2.5 Upload the guest ISOs

**Storage → datastore1 → Datastore browser → Create directory** `iso` →
**Upload** the Ubuntu Server ISO and the Windows ISO.

## Checkpoint

- `https://192.168.244.10/ui` works; *Host → Hardware* shows 4 CPUs and the RAM given to the VM.
- vSwitch0 has `vmnic0` up (link 10000 Mbps) and the port groups VM Network and Lab02-Network.
- `datastore1` (about 32 GB of the 160 GB disk; ESXi 8 keeps up to 128 GB for its
  own ESX-OSData volume) contains `iso/`.
- `esxcli hardware cpu global get` shows `HV Support: 3` when nested VT-x works,
  `0` when it does not (then VMs cannot be powered on).

## Evidence

- `images/esxi-dcui.png`: DCUI screen with 192.168.244.10.
- `images/esxi-host-client.png`: Host Client home (version 8.0.3, CPU, memory).
- `images/esxi-vswitch.png`: vSwitch0 topology diagram (Networking → vSwitch0).
- `images/esxi-datastore.png`: datastore1 with the ISOs.
