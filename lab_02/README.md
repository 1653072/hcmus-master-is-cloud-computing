# Lab 02: Private Cloud on VMware Workstation (TrueNAS: SMB, NFS, iSCSI)

Builds a small private-cloud datacenter on one laptop: VMware Workstation Pro
as the hypervisor, one virtual network, a Windows VM and a Linux VM that talk
over SSH, and a TrueNAS storage server with a RAID pool exporting SMB, NFS and
iSCSI shares named after our group number (**02**).

An ESXi 8.0 U3 host nested in Workstation adds the vSphere view of the same
datacenter: vSwitch0 with a port group, an NFS datastore served by TrueNAS and
a VM stored on it.

Everything is scripted: `scripts\run-all.ps1` creates the VMs, installs
TrueNAS, Ubuntu, Windows Server and ESXi unattended, configures the RAID pool
and the shares, and runs every client-side step (SSH, SMB copy, NFS copy, iSCSI
login + format + copy), one script per requirement. The report is
[`reports/report-vi.pdf`](reports/report-vi.pdf) (also `.docx`, screenshots included),
the console output of the last run is in [`reports/run-log.md`](reports/run-log.md). The manual procedure (including the ESXi path) is in
[`guides/`](guides/).

```mermaid
flowchart TB
    subgraph host["Physical host: Windows 11 laptop, Intel Core i7, 40 GB RAM"]
        subgraph hv["Hypervisor: VMware Workstation Pro 25H2"]
            subgraph net["Lab network: VMnet8 (NAT) 192.168.244.0/24, gateway/DNS .2"]
                win["Windows Server 2022 VM<br/>win-vm 192.168.244.32<br/>SSH client, SMB client,<br/>iSCSI initiator"]
                lin["Ubuntu 24.04 VM<br/>linux-vm 192.168.244.31<br/>SSH server, NFS client"]
                subgraph nas["TrueNAS SCALE 25.10 192.168.244.20 (VM: 2 vCPU, 6 GB)"]
                    boot[("boot-pool<br/>32 GB NVMe disk")]
                    pool[("pool 'tank': RAIDZ1<br/>4 × 20 GB + 1 hot spare")]
                    smb["SMB share 02_smb<br/>/mnt/tank/lab02/02_smb"]
                    nfs["NFS export<br/>/mnt/tank/lab02/02_nfs"]
                    isc["iSCSI target 02-block (alias 02_block)<br/>zvol tank/lab02/02_block (10 GB)"]
                    nfse["NFS export<br/>/mnt/tank/lab02/02_esxi"]
                    pool --> smb
                    pool --> nfs
                    pool --> isc
                    pool --> nfse
                end
                subgraph esx["ESXi 8.0 U3 esxi01 192.168.244.10 (VM: 4 vCPU, 12 GB)"]
                    vsw["vSwitch0 (uplink vmnic0)<br/>port groups: Management Network (vmk0),<br/>Lab02-Network"]
                    dsn[("datastore nfs-truenas<br/>NFS 3")]
                    nvm["VM lab02-nfs-vm"]
                    nvm --- vsw
                    nvm --- dsn
                end
            end
        end
    end

    win -- "SSH :22" --> lin
    win -- "SMB :445" --> smb
    lin -- "NFS :2049" --> nfs
    win -- "iSCSI :3260" --> isc
    dsn -- "NFS :2049" --> nfse
```

> `GROUP_NO=02` in [`config.env`](config.env); every script and share name
> follows it.

| Requirement component | Lab component |
|---|---|
| 1 hypervisor | VMware Workstation Pro 25H2 runs the VMs; ESXi 8.0 U3 is installed as a nested hypervisor inside it (see [ESXi on this laptop](#esxi-on-this-laptop)) |
| 1 network | VMnet8 (NAT), subnet 192.168.244.0/24; inside ESXi: vSwitch0 with the port group `Lab02-Network` |
| ≥ 1 Windows VM + ≥ 1 Linux VM | `win-vm` (Windows Server 2022 Evaluation) and `linux-vm` (Ubuntu Server 24.04) |
| SSH Windows → Linux | OpenSSH client on `win-vm` → `sshd` on `linux-vm` (`05-ssh-to-linux.ps1`) |
| Storage | TrueNAS SCALE VM with 5 virtual data disks in RAIDZ1 + spare, serving SMB, NFS, iSCSI |

### ESXi on this laptop

The requirement prefers ESXi installed on Workstation, with the rest built on
ESXi. Steps 11 and 12 do that as far as this laptop allows:

| Part | Result |
|---|---|
| ESXi 8.0 U3 nested in Workstation | Installed (`lab02-esxi`), Host Client at `https://192.168.244.10/ui` |
| Network inside ESXi | vSwitch0, uplink `vmnic0`, VMkernel `vmk0`, port group `Lab02-Network` |
| NFS datastore from TrueNAS | `nfs-truenas` = `192.168.244.20:/mnt/tank/lab02/02_esxi` |
| VM on the NFS datastore | `lab02-nfs-vm` created and registered; its files are on TrueNAS |
| Power on a VM inside ESXi | **Not possible here** (see below) |
| vCenter | Not done: it has to run as a VM, and the free ESXi licence cannot be managed by vCenter |

The laptop is company-managed: Hyper-V / VBS (Credential Guard) is switched on
by policy and cannot be turned off without administrator rights. Workstation
then runs on the Windows hypervisor and cannot pass VT-x/EPT into a VM:

- with *Virtualize Intel VT-x/EPT* on (`vhv.enable = TRUE`) Workstation refuses
  to power on the ESXi VM;
- with it off, ESXi installs and runs, but answers *"This host does not support
  Intel VT-x"* when one of its own VMs is powered on.

So the Windows VM, the Linux VM and TrueNAS run directly on Workstation, which
the requirement allows when the hardware cannot meet ESXi's needs. On a host
without Hyper-V / VBS the same scripts create the ESXi VM with nested VT-x, and
VMs inside ESXi start normally.

The 8.0U3e ISO carries the free ESXi licence, which makes the vSphere API
read-only. The scripts therefore configure ESXi with `esxcli` and `vim-cmd` over
SSH; the Host Client is not limited, and [`guides/02-esxi.md`](guides/02-esxi.md)
describes the same steps in the UI.

## IP plan

| Host | IP | Role |
|---|---|---|
| Physical host (VMnet8 adapter) | 192.168.244.1 | Workstation, browser for the web UIs |
| VMware NAT gateway / DNS | 192.168.244.2 | Internet access for all VMs |
| `esxi01` | 192.168.244.10 | Nested ESXi: VMkernel `vmk0`, Host Client, NFS client of TrueNAS |
| `vcsa` (not used) | 192.168.244.11 | Reserved for the optional vCenter |
| `truenas` | 192.168.244.20 | TrueNAS web UI, SMB, NFS, iSCSI |
| `linux-vm` | 192.168.244.31 | SSH server, NFS client |
| `win-vm` | 192.168.244.32 | SSH client, SMB client, iSCSI initiator |
| DHCP pool | 192.168.244.128–254 | Before the static IPs are set |

## Storage design

| Item | Value | Why |
|---|---|---|
| Data disks | 5 × 20 GB thin VMDKs, `disk.EnableUUID=TRUE` | The lab asks for 5 disks; the UUID gives each one a serial number TrueNAS can track |
| RAID | RAIDZ1 over 4 disks + 1 hot spare | Survives one disk failure; the spare starts resilvering automatically. Usable ≈ 3 × 20 GB |
| Pool / dataset | `tank` / `tank/lab02` | `lab02` groups the lab's shares |
| SMB | dataset `tank/lab02/02_smb` (SMB preset, NFSv4 ACL), share `02_smb`, user `labuser` | Path required: `mnt/pool_name/dataset_name/<group>_smb` |
| NFS | dataset `tank/lab02/02_nfs`, export to 192.168.244.0/24, maproot root | Path required: `mnt/pool_name/dataset_name/<group>_nfs` |
| iSCSI | zvol `tank/lab02/02_block` (10 GB, sparse), extent `02_block`, target `02_block` → LUN 0, portal 0.0.0.0:3260 | Name required: `<group>_block` (see note) |

IQN names only allow `a-z 0-9 . - :`. If TrueNAS rejects `02_block` as a
target name, `06-setup-storage.sh` creates the target as `02-block` and keeps
`02_block` as its alias, extent name and zvol name.

`RAID_TYPE` in `config.env` can be switched to `RAIDZ2` (all 5 disks, survives
2 failures), `MIRROR` (2 mirrored pairs + spare, RAID 10 style) or `STRIPE`
(no redundancy, for comparison only).

## Layout

| Path | Purpose |
|---|---|
| `config.env` | Group number, IP plan, pool/dataset names, RAID layout. Override in `.env` (git-ignored) |
| `guides/` | Step-by-step procedure, one file per phase (start with [`guides/README.md`](guides/README.md)) |
| `scripts/lib/LabConfig.ps1` | Shared PowerShell helpers: reads `config.env`, logging, port checks |
| `scripts/00-host-check.ps1` | Step 00: pre-flight check of the laptop: Workstation, RAM, disk, Hyper-V/VBS, VMnet8 subnet, ISOs |
| `scripts/host/New-LabVm.ps1` | Creates a Workstation VM (`truenas` with 1 + 5 disks, `esxi` with nested VT-x unless `-NoNestedHv`, `linux`, `windows`) |
| `scripts/host/Invoke-TrueNasSetup.ps1` | Copies `06-setup-storage.sh` to TrueNAS over SSH and runs it |
| `scripts/host/Get-LabStatus.ps1` | Which lab services answer on the network |
| `scripts/host/Remove-LabVm.ps1` | Power off and delete lab VMs |
| `scripts/host/vnc_console.py` | Drives a VM console over Workstation's VNC server (keys, text, screenshots, wait for a screen) |
| `scripts/host/make_iso.py` | Builds the small seed ISOs (Ubuntu `cidata`, Windows `autounattend`) |
| `scripts/run-all.ps1`, `scripts/NN-*.ps1` | The automated run: one numbered script per requirement (see above) |
| `scripts/linux/autoinstall/user-data.tpl` | Ubuntu autoinstall template |
| `scripts/windows/unattend/*.tpl` | Windows `autounattend.xml` and first-logon script templates |
| `scripts/truenas/06-setup-storage.sh` | Pool + RAID, datasets, SMB user/share, NFS export, zvol + iSCSI, services (via `midclt`) |
| `scripts/linux/05-setup-linux-vm.sh` | Linux VM: OpenSSH server, NFS/iSCSI clients, optional static IP |
| `scripts/linux/08-nfs-copy.sh` | Mounts the NFS share and copies a file into it |
| `scripts/linux/09-iscsi-copy.sh` | iSCSI discovery, login, GPT + ext4, mount, copy (Linux option) |
| `scripts/windows/05-setup-windows-vm.ps1` | Windows VM: OpenSSH client, ping rule, optional static IP, connectivity check |
| `scripts/windows/05-ssh-to-linux.ps1` | SSH from Windows to Linux (key-based after `-CopyKey`) |
| `scripts/windows/07-smb-copy.ps1` | Maps the SMB share and copies a file into it |
| `scripts/windows/09-iscsi-copy.ps1` | iSCSI initiator, connect, GPT + NTFS, copy (Windows option) |
| `reports/report-vi.docx`, `reports/report-vi.pdf` | Lab report (Vietnamese, same layout as Lab 01) |
| `reports/run-log.md` | Console output of every step, written by `scripts/run-all.ps1` |
| `docs/` | Local only (git-ignored): requirement, vSphere book, installers, demo script |

## Requirement → implementation

| Requirement | Where |
|---|---|
| Draw the group's datacenter architecture | Diagram above; [`reports/report-vi.pdf`](reports/report-vi.pdf) chapter 2 |
| 1 hypervisor | `01-hypervisor-network.ps1` (Workstation), `11-esxi-hypervisor.ps1` (nested ESXi, [`guides/02-esxi.md`](guides/02-esxi.md)) |
| 1 network | [`guides/01-host-setup.md`](guides/01-host-setup.md) (VMnet8 = 192.168.244.0/24), vSwitch0 + port group in `11-esxi-hypervisor.ps1` |
| Windows VM + Linux VM on that network | [`guides/04-vms-and-ssh.md`](guides/04-vms-and-ssh.md) |
| SSH from Windows (client) to Linux (server) | `05-setup-linux-vm.sh` + `05-ssh-to-linux.ps1` |
| VM with 5 virtual disks running TrueNAS | `New-LabVm.ps1 -Role truenas`, [`guides/03-truenas.md`](guides/03-truenas.md) |
| Configure RAID | `06-setup-storage.sh` step 1 (RAIDZ1 + spare) |
| SMB share `…/<group>_smb` | `06-setup-storage.sh` steps 2–3 |
| NFS share `…/<group>_nfs` | `06-setup-storage.sh` steps 2, 4 |
| iSCSI share `<group>_block` | `06-setup-storage.sh` step 5 |
| Copy a file from Windows to SMB | `07-smb-copy.ps1` ([`guides/05-shares.md`](guides/05-shares.md)) |
| Copy a file from Linux to NFS | `08-nfs-copy.sh` |
| Use iSCSI: initialise the disk, copy a file | `09-iscsi-copy.ps1` (Windows) or `09-iscsi-copy.sh` (Linux) |
| Optional: NFS datastore on ESXi + VM on it | `12-esxi-nfs-datastore.ps1` ([`guides/06-optional-esxi-nfs-vcenter.md`](guides/06-optional-esxi-nfs-vcenter.md)) |
| Optional: vCenter | Not done; procedure in [`guides/06-optional-esxi-nfs-vcenter.md`](guides/06-optional-esxi-nfs-vcenter.md) |
| Video with every member | <https://www.youtube.com/watch?v=r7BG4B7jGl4> (also in [`reports/report-vi.pdf`](reports/report-vi.pdf) chapter 6) |

## Fully automated run (one command)

`scripts\run-all.ps1` builds the whole lab from nothing, one script per
requirement, with no clicks: it creates the VMs, installs TrueNAS (driven over
the VM's VNC console), Ubuntu (autoinstall seed) and Windows Server 2022
(autounattend), then configures and tests everything over SSH.

```powershell
cd lab_02
powershell -ExecutionPolicy Bypass -File scripts\run-all.ps1           # ~60-80 min
powershell -ExecutionPolicy Bypass -File scripts\run-all.ps1 -From 6   # resume at step 06
powershell -ExecutionPolicy Bypass -File scripts\run-all.ps1 -Pause    # video demo: Enter between steps
powershell -ExecutionPolicy Bypass -File scripts\run-all.ps1 -From 11  # only the ESXi part (steps 11-12)
```

| Step | Requirement | Script | What it does |
|---|---|---|---|
| 00 | Laptop ready? | `scripts/00-host-check.ps1` | Workstation, CPU/RAM/disk, Hyper-V/VBS, VMnet8, ISOs (changes nothing) |
| 01 | 1 hypervisor + 1 network | `scripts/01-hypervisor-network.ps1` | Workstation version, VMnet8 (NAT) subnet/gateway, IP plan |
| 02 | VM with 5 disks running TrueNAS | `scripts/02-truenas-vm.ps1` | NVMe boot disk + 5 SATA disks; installer driven over VNC; static IP, SSH key, sudo |
| 03 | Linux VM on the network | `scripts/03-linux-vm.ps1` | Ubuntu 24.04.5 autoinstall (cidata seed ISO): static IP, user, SSH key, NFS/iSCSI tools |
| 04 | Windows VM on the network | `scripts/04-windows-vm.ps1` | Windows Server 2022 eval, `autounattend.xml`; first logon sets IP + OpenSSH server |
| 05 | SSH Windows → Linux | `scripts/05-ssh-windows-to-linux.ps1` | Copies the scripts to both VMs, runs `05-setup-*-vm`, installs the Windows key on Linux, runs `05-ssh-to-linux.ps1` on win-vm |
| 06 | RAID + SMB/NFS/iSCSI shares | `scripts/06-truenas-storage.ps1` | Runs `06-setup-storage.sh` on TrueNAS |
| 07 | Copy Windows → SMB | `scripts/07-smb-copy-windows.ps1` | Runs `07-smb-copy.ps1` on win-vm (as a scheduled task: needs a password logon) |
| 08 | Copy Linux → NFS | `scripts/08-nfs-copy-linux.ps1` | Runs `08-nfs-copy.sh` on linux-vm |
| 09 | iSCSI: init disk + copy | `scripts/09-iscsi-windows.ps1` | Runs `09-iscsi-copy.ps1` on win-vm (`-Client linux` for the Linux variant) |
| 10 | Check everything | `scripts/10-verify.ps1` | Pool/RAID, datasets, shares, services, files seen on TrueNAS, NFS mount, iSCSI session |
| 11 | ESXi on Workstation + its network | `scripts/11-esxi-hypervisor.ps1` | ESXi VM, installer and DCUI driven over VNC, then `esxcli`: static IP, host name, vSwitch0 policy, port group `Lab02-Network` |
| 12 | NFS datastore on ESXi + VM on it | `scripts/12-esxi-nfs-datastore.ps1` | TrueNAS dataset `02_esxi` + export, `esxcli storage nfs add`, VM `lab02-nfs-vm` on the datastore, power-on attempt |

Scripts inside `scripts/windows`, `scripts/linux` and `scripts/truenas` carry the number of
the step that runs them (e.g. `07-smb-copy.ps1` is run by step 07). Each step skips what is already done. Output: `.state\logs\NN-*.log` and
`reports\run-log.md` (passwords masked). Generated passwords and the lab SSH key
live in `.state\` (git-ignored); `scripts\host\Remove-LabVm.ps1 -Role truenas,linux,windows`
deletes the VMs.

Extra host requirements for the automated run: Python 3 with
`pip install vncdotool pycdlib`, the OpenSSH client, and the ISOs named in
`config.env` (`UBUNTU_ISO`, `WINDOWS_ISO`, `TRUENAS_ISO`) in `docs/ggDriveSoftware/`.

## Usage (manual, step by step)

Prerequisites on the laptop: VMware Workstation Pro 17.5+ (free for personal
use), the ISOs in `docs/ggDriveSoftware/`, a Windows ISO (Windows 10 or Server
2022 evaluation) and an Ubuntu Server 24.04 ISO.

```powershell
cd lab_02
# 0. set GROUP_NO in config.env (or .env)
powershell -ExecutionPolicy Bypass -File scripts\00-host-check.ps1

# 1. VMs on Workstation (each opens the installer in the Workstation window)
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role esxi
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role truenas
#    -> install ESXi and TrueNAS, set their static IPs (guides 02, 03)
#    -> create win-vm and linux-vm on Workstation (guide 04); on a host
#       without Hyper-V / VBS they can be created inside ESXi instead

# 2. TrueNAS: RAID pool + SMB + NFS + iSCSI in one go (SSH service enabled in the UI)
powershell -ExecutionPolicy Bypass -File scripts\host\Invoke-TrueNasSetup.ps1
```

On the **Linux VM** (`git clone` this repository, or copy `lab_02/`):

```bash
sudo bash scripts/linux/05-setup-linux-vm.sh --static   # sshd + clients + 192.168.244.31
sudo bash scripts/linux/08-nfs-copy.sh                  # mount 02_nfs, copy a file
sudo bash scripts/linux/09-iscsi-copy.sh                # (Linux option for iSCSI)
```

On the **Windows VM** (elevated PowerShell):

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\windows\05-setup-windows-vm.ps1 -Static      # ssh client + 192.168.244.32
.\scripts\windows\05-ssh-to-linux.ps1 -CopyKey         # SSH Windows -> Linux
.\scripts\windows\07-smb-copy.ps1                      # map \\192.168.244.20\02_smb, copy a file
.\scripts\windows\09-iscsi-copy.ps1                    # connect 02_block, GPT+NTFS, copy a file
```

`scripts\host\Get-LabStatus.ps1` shows at any time which services answer.

## Hardware notes

- **RAM.** As deployed: ESXi 12 GB, TrueNAS 6 GB, Windows 4 GB, Linux 2 GB,
  plus Workstation overhead, fits in a 32–40 GB laptop (set in `.env`; the
  `config.env` defaults are ESXi 16 GB, TrueNAS 8 GB). vCenter (tiny: 14 GB) does not
  fit alongside everything else on 40 GB; run it only with the Windows VM
  powered off, or skip it.
- **Hyper-V / VBS.** When Windows runs its own hypervisor (Hyper-V, WSL2,
  Windows Sandbox, Memory Integrity / Core Isolation), Workstation runs on top
  of it and cannot expose VT-x/EPT to a guest, so ESXi refuses to start VMs.
  `00-host-check.ps1` detects this and step 11 then creates the ESXi VM without
  nested VT-x; [`guides/01-host-setup.md`](guides/01-host-setup.md) shows how to
  turn the Windows hypervisor off where that is allowed.
- **Apple Silicon Macs** (VMware Fusion) cannot run x86 ESXi. Use Fusion as the
  hypervisor with ARM guests and `TrueNAS-SCALE-25.04.2-aarch64.iso`; the
  TrueNAS and client scripts are the same.
- **Windows 11 as a guest** needs a TPM: on ESXi that requires vCenter with a
  key provider. Windows 10 or Windows Server 2022 avoid it.

## Notes

- **Security.** This is a lab: NFS is exported to the whole subnet with
  root mapped to root, the iSCSI target has no CHAP and allows every initiator,
  and the NFS directory is mode 0777. Production would restrict NFS to host
  IPs, use CHAP (or mutual CHAP) and per-initiator groups, and keep the storage
  network on a separate VLAN.
- **One iSCSI client at a time.** The LUN holds a normal NTFS or ext4 file
  system; mounting it on two machines at once corrupts it. Disconnect it on one
  side (`09-iscsi-copy.ps1 -Disconnect` / `09-iscsi-copy.sh --logout`) before using
  it on the other.
- **Large files.** ISOs, DMGs, the PDF and the `vms/` folder are git-ignored.
