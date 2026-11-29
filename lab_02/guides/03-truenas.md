# 3. TrueNAS SCALE with 5 virtual disks

TrueNAS runs as its own Workstation VM, next to ESXi on the same VMnet8
network, playing the role of the datacenter's shared storage array (NAS for
SMB/NFS, SAN for iSCSI).

## 3.1 Create the VM

```powershell
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role truenas
```

| Device | Value |
|---|---|
| CPU / RAM | 2 vCPU, 8 GB (TrueNAS minimum) |
| `sata0:0` | 32 GB boot disk (TrueNAS OS, `boot-pool`) |
| `sata0:1` | CD: `TrueNAS-SCALE-25.10.0.iso` |
| `sata0:2` … `sata0:6` | **5 × 20 GB data disks** (`lab02-truenas-data1..5.vmdk`) |
| NIC | vmxnet3 on VMnet8 |
| `disk.EnableUUID` | `TRUE` → each disk has a serial, so TrueNAS can identify disks |

(By hand: *New Virtual Machine → Custom → Linux / Debian 12 64-bit*, 8 GB, then
*Add… → Hard Disk → SATA → 20 GB* five times, and add
`disk.EnableUUID = "TRUE"` to the .vmx.)

## 3.2 Install TrueNAS

1. Boot → *Start TrueNAS SCALE Installation* → **1 Install/Upgrade**.
2. Select **only the 32 GB disk** (`sda`) with space, then OK. Do not select
   the 20 GB disks, they become the RAID pool.
3. *Administrative user (truenas_admin)* → set a password.
4. *Allow EFI boot* → Yes. When done, disconnect the CD and choose
   **3 Reboot System**.

## 3.3 Static IP (console menu)

After the reboot the console shows the web UI URL (DHCP address). Set the
static IP either in the console or in the web UI:

- Console: **1 Configure network interfaces** → `ens160` (or `eth0`) →
  *ipv4_dhcp: No*, *aliases*: `192.168.244.20/24` → save → apply/persist.
  **2 Configure network settings**: hostname `truenas`, nameserver1
  `192.168.244.2`, IPv4 default gateway `192.168.244.2`.
- Web UI: *Network → Interfaces → edit → DHCP off → alias
  192.168.244.20/24 → Test Changes → Save Changes* (confirm within 60 s);
  *Global Configuration*: gateway and DNS `192.168.244.2`.

Open `http://192.168.244.20` and log in as `truenas_admin`.

## 3.4 Storage: RAID, datasets, shares (scripted)

Enable SSH for the admin account once: *System → Services → SSH* → edit →
tick *Allow Password Authentication* → save, then start it. On the host:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\host\Invoke-TrueNasSetup.ps1
```

It copies [`scripts/truenas/06-setup-storage.sh`](../scripts/truenas/06-setup-storage.sh)
and `config.env` to `/tmp/lab02`, runs it with `sudo`, and asks for the
password of the SMB user `labuser`. Without SSH: open *System → Shell*, paste
the two files (or `git clone` the repository on TrueNAS) and run
`sudo bash 06-setup-storage.sh`.

The script runs these steps through the TrueNAS middleware (`midclt`), the
same API the web UI uses, and skips anything that already exists:

| Step | API call | Result (GROUP_NO=05) |
|---|---|---|
| 1. RAID pool | `pool.create` | `tank` = RAIDZ1 (`sdb sdc sdd sde`) + spare `sdf` |
| 2. Datasets | `pool.dataset.create` | `tank/lab02`, `tank/lab02/02_smb` (SMB preset), `tank/lab02/02_nfs`, zvol `tank/lab02/02_block` 10 GB |
| 3. SMB | `user.create`, `sharing.smb.create` | user `labuser` (SMB auth), share `02_smb` → `/mnt/tank/lab02/02_smb` |
| 4. NFS | `sharing.nfs.create` | export `/mnt/tank/lab02/02_nfs` to `192.168.244.0/24`, maproot root |
| 5. iSCSI | `iscsi.portal/initiator/target/extent/targetextent.create` | portal 0.0.0.0:3260, target `02_block` (or `02-block`), extent `02_block` → LUN 0 |
| 6. Services | `service.update`, `service.control` | SMB, NFS, iSCSI running and started on boot |

## 3.5 Same thing in the web UI (for the video / if you prefer clicking)

1. **Storage → Create Pool**: name `tank` → *Data*: Layout **RAIDZ1**, Width
   **4**, Number of VDEVs 1 → *Spare*: 1 disk → Review → **Create Pool**.
2. **Datasets → tank → Add Dataset** `lab02` (preset Generic). Under
   `lab02`: **Add Dataset** `02_smb` (preset **SMB**), `02_nfs` (preset
   Generic); **Add Zvol** `02_block`, size 10 GiB, sparse.
3. **Credentials → Users → Add**: `labuser`, password, *SMB User* ticked.
   **Datasets → 02_smb → Permissions → Edit**: owner `labuser`.
4. **Shares → Windows (SMB) Shares → Add**: path `/mnt/tank/lab02/02_smb`,
   name `02_smb` → save → enable the SMB service when asked.
5. **Shares → Unix (NFS) Shares → Add**: path `/mnt/tank/lab02/02_nfs`,
   *Networks* `192.168.244.0/24`, *Advanced → Maproot User/Group* `root` →
   save → enable NFS.
6. **Shares → Block (iSCSI) → Wizard**: name `02_block` (use `02-block` if
   refused), extent *Device* → zvol `tank/lab02/02_block`, sharing platform
   *Modern OS*, portal *0.0.0.0*, initiators empty (allow all) → save → enable
   iSCSI.

## 3.6 RAID choice (5 disks × 20 GB)

| Layout | Disks used | Usable | Survives | Notes |
|---|---|---|---|---|
| Stripe (RAID 0) | 5 | ~100 GB | 0 failures | Fastest, no protection |
| Mirror pairs (RAID 10) | 4 + 1 spare | ~40 GB | 1 per pair | Best random IOPS (good for VMs) |
| **RAIDZ1 (≈ RAID 5) + spare** | **4 + 1 spare** | **~60 GB** | **1, then rebuilds onto the spare** | **Chosen: balance of space and safety, demonstrates hot spare** |
| RAIDZ2 (≈ RAID 6) | 5 | ~60 GB | 2 failures | Safer for large disks; no spare |
| RAIDZ3 | 5 | ~40 GB | 3 failures | Overkill for 5 disks |

Optional fault demo (good for the video): *VM Settings* → remove one 20 GB
disk from the running TrueNAS VM (or *Storage → Manage Devices → Offline*); the
pool turns **DEGRADED**, the spare starts **resilvering**, data stays
readable; `zpool status tank` shows it.

## Checkpoint

On TrueNAS (*System → Shell*):

```bash
zpool status tank          # raidz1-0 with 4 disks ONLINE, spares: 1 AVAIL
zfs list -r tank/lab02     # 02_smb, 02_nfs, 02_block (volume)
midclt call sharing.smb.query | jq '.[].path'
midclt call sharing.nfs.query | jq '.[].path'
midclt call iscsi.target.query | jq '.[] | {name, alias}'
```

## Evidence

- `images/truenas-vm-disks.png`: Workstation VM settings with 6 hard disks.
- `images/truenas-dashboard.png`: TrueNAS dashboard (version, IP).
- `images/truenas-pool.png`: *Storage* page / `zpool status tank`.
- `images/truenas-datasets.png`: *Datasets* tree under `tank/lab02`.
- `images/truenas-shares.png`: *Shares* page (SMB, NFS, iSCSI, all running).
- The output of `Invoke-TrueNasSetup.ps1` is kept in `reports/run-log.md` (step 06) when run through `run-all.ps1`.
