# 6. Optional: NFS datastore on ESXi, VM on it, vCenter

Not required by the lab. Book reference: Chapter 6 (NFS datastores) and
Chapter 3 (vCenter Server).

Automated: `scripts\12-esxi-nfs-datastore.ps1` does sections 6.1 and 6.2
(dataset + export on TrueNAS, datastore on ESXi, VM on the datastore, power-on
attempt). vCenter (6.3) is manual.

## 6.1 NFS datastore from TrueNAS

ESXi mounts NFS as root, so use a dedicated dataset with maproot root (do not
reuse the 02_nfs share the Linux VM writes to).

On TrueNAS (*System → Shell*, as root):

```bash
midclt call pool.dataset.create '{"name":"tank/lab02/02_esxi","share_type":"GENERIC"}'
midclt call sharing.nfs.create '{"path":"/mnt/tank/lab02/02_esxi","hosts":["192.168.244.10"],"maproot_user":"root","maproot_group":"root","comment":"ESXi datastore"}'
```

In the ESXi Host Client: **Storage → New datastore → Mount NFS datastore**:

| Field | Value |
|---|---|
| Name | `nfs-truenas` |
| NFS server | `192.168.244.20` |
| NFS share | `/mnt/tank/lab02/02_esxi` |
| NFS version | NFS 3 (or NFS 4.1) |

Or from the ESXi shell:
`esxcli storage nfs add -H 192.168.244.20 -s /mnt/tank/lab02/02_esxi -v nfs-truenas`.

## 6.2 A VM on the NFS datastore

*Create / Register VM* → name `lab02-nfs-vm` → storage **nfs-truenas** → Linux /
Other Linux 64-bit, 1 vCPU, 512 MB–1 GB, 4 GB thin disk, network adapter on
`Lab02-Network`. A small ISO is enough (for example Alpine `alpine-virt-*.iso`
or the Ubuntu ISO already on datastore1). Power it on and show in *Storage →
nfs-truenas → Datastore browser* that its `.vmx`/`.vmdk` files live on TrueNAS;
on TrueNAS `ls /mnt/tank/lab02/02_esxi/lab02-nfs-vm`.

> Without nested VT-x (Windows host with Hyper-V / VBS, `HV Support: 0`) the
> VM is created and stored on TrueNAS, but *Power on* fails with *"This host
> does not support Intel VT-x"*. That is the state of the group's laptop.

This is the shared-storage pattern of a real datacenter: VM disks live on the
storage array, so any ESXi host that mounts the same datastore can run the VM
(the basis of vMotion and HA).

## 6.3 vCenter Server Appliance (VCSA 8.0 U3)

Not done on the group's laptop: VCSA is a VM, so the ESXi host must be able to
power on VMs (nested VT-x), and a host with the free ESXi licence cannot be
added to vCenter (remove the licence in *Manage → Licensing* to fall back to
the 60-day evaluation mode first).

Resource warning: VCSA *tiny* needs 2 vCPU, **14 GB RAM**, ~580 GB thin
storage. On a 40 GB laptop, power off the Windows VM first, or deploy VCSA as
a Workstation VM instead of inside ESXi.

1. Mount `VMware-VCSA-all-8.0.3-24322831.iso` on the host, run
   `vcsa-ui-installer\win32\installer.exe` → **Install**.
2. Stage 1 (deploy): target ESXi `192.168.244.10`, root; VM name `vcsa`;
   size *Tiny*; datastore `datastore1`, *thin disk mode*; network *VM Network*,
   IPv4 static `192.168.244.11/24`, gateway/DNS `192.168.244.2`, FQDN = the IP
   (no DNS server in the lab).
3. Stage 2 (configure): NTP or host time sync, SSO domain `vsphere.local`,
   administrator password, skip CEIP.
4. `https://192.168.244.11/ui` → *New Datacenter* `HCMUS-Lab02` → *Add Host*
   `192.168.244.10` → the VMs and datastores appear under the host.

## Evidence

- `images/esxi-nfs-datastore.png`, `images/esxi-nfs-vm.png`.
- `images/vcenter-inventory.png` (if vCenter was installed).
