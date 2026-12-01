# Lab 02 procedure

Do the guides in order. Each ends with a **Checkpoint** (what to verify) and
**Evidence** (what to screenshot into `images/` and the
console output, which `run-all.ps1` writes to `reports/run-log.md`).

| # | Guide | Result | Time |
|---|---|---|---|
| 1 | [Host setup](01-host-setup.md) | Workstation installed, Hyper-V/VBS off, VMnet8 = 192.168.244.0/24 | 30 min |
| 2 | [ESXi hypervisor](02-esxi.md) | ESXi 8 at 192.168.244.10, vSwitch0 / VM Network, ISOs on datastore1 | 45 min |
| 3 | [TrueNAS with 5 disks](03-truenas.md) | TrueNAS at 192.168.244.20, RAIDZ1 pool, SMB/NFS/iSCSI shares | 45 min |
| 4 | [Windows + Linux VMs, SSH](04-vms-and-ssh.md) | `win-vm` and `linux-vm` on the lab network, SSH Windows → Linux | 60 min |
| 5 | [Using the shares](05-shares.md) | File copied to SMB (Windows), to NFS (Linux), to the iSCSI disk | 30 min |
| 6 | [Optional: NFS datastore, vCenter](06-optional-esxi-nfs-vcenter.md) | VM running from an NFS datastore on TrueNAS; vCenter | 60+ min |
| – | Video | Presentation + demo with every member (link in the report) | 30 min |

Two paths, depending on the laptop (see `scripts\00-host-check.ps1`):

```mermaid
flowchart LR
    c{"00-host-check.ps1:<br/>Windows hypervisor off<br/>and ≥ 32 GB RAM?"}
    c -- yes --> a["Path A (preferred)<br/>Workstation → ESXi VM → win-vm, linux-vm<br/>Workstation → TrueNAS VM"]
    c -- no --> b["Path B<br/>Workstation → win-vm, linux-vm, TrueNAS VM<br/>(Workstation is the hypervisor)"]
```

In path B create the two VMs with `New-LabVm.ps1 -Role windows|linux -Iso <path>`
(guide 4, section B). ESXi can still be installed next to them without nested
VT-x (guide 2, `New-LabVm.ps1 -Role esxi -NoNestedHv`) to work with its Host
Client, virtual switch, port groups and an NFS datastore (guide 6); only
powering on VMs inside ESXi needs path A. The group's laptop is path B + ESXi.
