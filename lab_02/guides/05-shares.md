# 5. Using the shares: SMB, NFS, iSCSI

| Share | Protocol / port | Type | Client in this lab |
|---|---|---|---|
| `\\192.168.244.20\02_smb` | SMB 3 / TCP 445 | File (NAS) | Windows VM |
| `192.168.244.20:/mnt/tank/lab02/02_nfs` | NFS v4 / TCP 2049 | File (NAS) | Linux VM |
| `iqn.2005-10.org.freenas.ctl:02_block`, LUN 0 | iSCSI / TCP 3260 | Block (SAN) | Windows VM (or Linux VM) |

SMB and NFS share **files**: TrueNAS owns the file system (ZFS) and clients
read/write files over the network. iSCSI shares a **block device**: TrueNAS
only provides raw blocks (the zvol); the client partitions and formats it
(NTFS/ext4) and owns the file system, like a local disk.

## 5.1 SMB: copy a file from the Windows VM

```powershell
.\scripts\windows\07-smb-copy.ps1                       # generated evidence file
.\scripts\windows\07-smb-copy.ps1 -File C:\Users\Public\Documents\report.pdf
```

The script checks port 445, maps `S:` to `\\192.168.244.20\02_smb` as
`labuser` (asks for the password), shows the SMB dialect (3.1.1), copies the
file and lists the share. By hand: *File Explorer → This PC → Map network
drive* → `\\192.168.244.20\02_smb`, *Connect using different credentials*.

Verify on TrueNAS: `ls -l /mnt/tank/lab02/02_smb`.

## 5.2 NFS: copy a file from the Linux VM

```bash
sudo bash scripts/linux/08-nfs-copy.sh            # generated evidence file
sudo bash scripts/linux/08-nfs-copy.sh --persist  # also add to /etc/fstab
```

The script runs `showmount -e 192.168.244.20`, mounts
`192.168.244.20:/mnt/tank/lab02/02_nfs` on `/mnt/nfs` (NFSv4), copies the file
and lists the directory. By hand:

```bash
sudo mkdir -p /mnt/nfs
sudo mount -t nfs 192.168.244.20:/mnt/tank/lab02/02_nfs /mnt/nfs
cp ~/hello.txt /mnt/nfs/ && ls -l /mnt/nfs
```

Verify on TrueNAS: `ls -l /mnt/tank/lab02/02_nfs`.

## 5.3 iSCSI: connect, initialise the disk, copy a file

Pick **one** client. The LUN holds an ordinary (non-cluster) file system, so it
must never be mounted by two machines at the same time.

### Windows VM (recommended for the video: Disk Management shows the new disk)

```powershell
.\scripts\windows\09-iscsi-copy.ps1             # connect + initialise + copy
.\scripts\windows\09-iscsi-copy.ps1 -Disconnect # when done / before using Linux
```

Steps the script performs (same as the GUI *iSCSI Initiator* →
*Discovery → Discover Portal* `192.168.244.20` → *Targets → Connect*, then
*Disk Management → Initialize Disk (GPT) → New Simple Volume (NTFS)*):

1. Starts the **Microsoft iSCSI Initiator** service (`MSiSCSI`, automatic).
2. `New-IscsiTargetPortal 192.168.244.20:3260` → *SendTargets* discovery.
3. `Connect-IscsiTarget` to `…:02_block`, persistent (reconnects after reboot).
4. The LUN appears as a new disk with *BusType iSCSI*, ~10 GB, **RAW**.
5. `Initialize-Disk -PartitionStyle GPT`, `New-Partition -UseMaximumSize`,
   `Format-Volume NTFS -NewFileSystemLabel 02_block`.
6. Copies the evidence file onto the new drive letter and lists it.

### Linux VM (alternative)

```bash
sudo bash scripts/linux/09-iscsi-copy.sh            # discover, login, GPT + ext4, mount /mnt/iscsi, copy
sudo bash scripts/linux/09-iscsi-copy.sh --logout
```

Equivalent commands: `iscsiadm -m discovery -t st -p 192.168.244.20`,
`iscsiadm -m node -T <iqn> -p 192.168.244.20 --login`, `lsblk` (new `sdb`),
`parted`, `mkfs.ext4`, `mount`.

Verify on TrueNAS: *Shares → Block (iSCSI)* shows the session
(*System → Shell*: `midclt call iscsi.global.sessions | jq`), and
`zfs list tank/lab02/02_block` shows *USED* growing after the format. TrueNAS
cannot read the file itself: it only sees blocks.

## Checkpoint

| Check | Expected |
|---|---|
| `ls /mnt/tank/lab02/02_smb` on TrueNAS | `from-windows-WIN-VM-<time>.txt` |
| `ls /mnt/tank/lab02/02_nfs` on TrueNAS | `from-linux-linux-vm-<time>.txt` |
| Windows Disk Management / `lsblk` on Linux | a 10 GB iSCSI disk with the `02_block` volume and the copied file |

## Evidence

- `images/smb-copy.png`: `07-smb-copy.ps1` output or Explorer with `S:`.
- `images/nfs-copy.png`: `08-nfs-copy.sh` output (`findmnt`, `ls -l`).
- `images/iscsi-initiator.png`: iSCSI Initiator *Targets* tab, *Connected*.
- `images/iscsi-disk.png`: Disk Management with the new NTFS volume / `iscsi-copy` output.
- `images/truenas-files.png`: TrueNAS shell listing both share directories.
