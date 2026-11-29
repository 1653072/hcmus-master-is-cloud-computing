# 4. Windows VM + Linux VM, SSH from Windows to Linux

Book reference: Chapter 9 (creating VMs, guest OS install, VMware Tools).

## 4.A Path A: VMs inside ESXi (Host Client)

**Virtual Machines → Create / Register VM → Create a new virtual machine.**

| | `linux-vm` | `win-vm` |
|---|---|---|
| Guest OS family / version | Linux / Ubuntu Linux (64-bit) | Windows / Microsoft Windows Server 2022 (64-bit) or Windows 10 (64-bit) |
| Storage | datastore1 | datastore1 |
| CPU / RAM | 2 vCPU, 2 GB | 2 vCPU, 4 GB |
| Hard disk | 20 GB, thin provisioned | 60 GB, thin provisioned |
| Network adapter 1 | **VM Network**, VMXNET 3 | **VM Network**, E1000e (Windows has the driver built in) |
| CD/DVD | Datastore ISO file → `iso/ubuntu-24.04…iso`, *Connect at power on* | `iso/<windows>.iso`, *Connect at power on* |

Both VMs are on the same port group **VM Network** → same vSwitch → same
VMnet8 subnet as TrueNAS: this is the single lab network.

## 4.B Path B: VMs directly on Workstation

```powershell
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role linux   -Iso D:\iso\ubuntu-24.04.3-live-server-amd64.iso
powershell -ExecutionPolicy Bypass -File scripts\host\New-LabVm.ps1 -Role windows -Iso D:\iso\windows-server-2022.iso
```

## 4.1 Install Ubuntu Server (`linux-vm`)

Defaults everywhere, except:

- Network: leave DHCP for now (the script sets the static IP later).
- Profile: name `student`, server name `linux-vm` (`LINUX_USER` in `config.env`).
- **Install OpenSSH server**: tick it.
- After reboot: `sudo apt install -y open-vm-tools git` (VMware Tools).

Get the lab scripts and prepare the VM:

```bash
git clone https://github.com/1653072/hcmus-master-is-cloud-computing.git
cd hcmus-master-is-cloud-computing/lab_02
# put the same GROUP_NO as on TrueNAS into .env if it differs from config.env
sudo bash scripts/linux/05-setup-linux-vm.sh --static    # IP becomes 192.168.244.31
```

`05-setup-linux-vm.sh` installs and enables `openssh-server`, installs the NFS
(`nfs-common`), iSCSI (`open-iscsi`) and SMB (`cifs-utils`) clients, writes a
netplan file with `192.168.244.31/24` (gateway/DNS `.2`) and prints the SSH host
key fingerprint.

## 4.2 Install Windows (`win-vm`)

- Windows Server 2022 evaluation: *Standard (Desktop Experience)*; Windows 10:
  *Pro*. Local administrator account.
- Computer name `win-vm` (*Settings → System → About → Rename*).
- Install VMware Tools: Host Client → VM → *Actions → Guest OS → Install VMware
  Tools* (or skip; E1000e works without it).
- Copy `lab_02` to the VM: download the repository ZIP from GitHub in the
  browser (*Code → Download ZIP*) and extract it, or `git clone`.

Elevated PowerShell:

```powershell
cd C:\lab\hcmus-master-is-cloud-computing\lab_02
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\windows\05-setup-windows-vm.ps1 -Static       # OpenSSH client, ping rule, IP 192.168.244.32
```

## 4.3 SSH: Windows (client) → Linux (server)

```powershell
.\scripts\windows\05-ssh-to-linux.ps1 -CopyKey      # first time: Linux password once, installs the key
.\scripts\windows\05-ssh-to-linux.ps1               # key-based: prints server, user, client IP, OS
.\scripts\windows\05-ssh-to-linux.ps1 -Interactive  # interactive shell for the demo
```

What happens:

1. TCP check to `192.168.244.31:22`, then `ssh-keyscan` shows the server's
   ED25519 host key fingerprint (compare with `05-setup-linux-vm.sh` output: this
   is how SSH proves the server's identity).
2. `ssh-keygen` creates `%USERPROFILE%\.ssh\id_ed25519` for the Windows user.
3. `-CopyKey` appends the public key to `~/.ssh/authorized_keys` on Linux.
4. The proof command prints `client: 192.168.244.32` (from `$SSH_CLIENT`): the
   connection really comes from the Windows VM.

Plain command for the video: `ssh student@192.168.244.31`.
On Linux, `who` and `sudo journalctl -u ssh -n 20` show the login from
192.168.244.32.

## Checkpoint

- `ping 192.168.244.31` from `win-vm` and `ping 192.168.244.32` from `linux-vm`.
- `05-ssh-to-linux.ps1` ends with *SSH from WIN-VM (Windows, client) to
  192.168.244.31 (Linux, server) works*.

## Evidence

- `images/esxi-vms.png`: Host Client → Virtual Machines with both VMs running.
- `images/linux-setup.png`: output of `05-setup-linux-vm.sh`.
- `images/windows-setup.png`: output of `05-setup-windows-vm.ps1`.
- `images/ssh-windows-to-linux.png`: `05-ssh-to-linux.ps1` output / interactive session.
