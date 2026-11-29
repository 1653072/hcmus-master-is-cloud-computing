# 1. Host setup (physical laptop)

## 1.1 Install VMware Workstation Pro

1. Download **VMware Workstation Pro 17.6 / 25H2 for Windows** (free for
   personal use) from <https://support.broadcom.com/group/ecx/free-downloads>
   (Broadcom account needed) or from the course Google Drive folder.
2. Install with the defaults, reboot.

## 1.2 Turn off Hyper-V / VBS (needed for ESXi only)

ESXi needs hardware virtualization *inside* its VM ("nested" VT-x/EPT). When
Windows itself runs a hypervisor, Workstation becomes a guest of it and the
option **Virtualize Intel VT-x/EPT** fails with *"Virtualized Intel VT-x/EPT is
not supported on this platform"*.

Check: `scripts\00-host-check.ps1`, or `msinfo32` → *System Summary* →
"A hypervisor has been detected" / "Virtualization-based security: Running".

To turn it off (elevated PowerShell, then reboot):

```powershell
# Windows features that start the hypervisor
Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart
Disable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -NoRestart   # WSL2
Disable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -NoRestart
Disable-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -NoRestart  # Sandbox
bcdedit /set hypervisorlaunchtype off
```

Then *Windows Security → Device security → Core isolation → Memory
integrity: Off*, reboot, and run `00-host-check.ps1` again.

> On a company-managed laptop, VBS/Credential Guard may be enforced by policy
> and cannot be turned off. Use **path B** (no ESXi) on that machine, or do
> path A on a teammate's personal machine. To undo afterwards:
> `bcdedit /set hypervisorlaunchtype auto` and re-enable the features.

Also enable **Intel VT-x** (or AMD-V/SVM) in the BIOS/UEFI if it is off.

## 1.3 The lab network (VMnet8, NAT)

The lab uses **one network**: Workstation's NAT network VMnet8, set to a fixed
subnet so that the IP plan in `config.env` works on every member's machine.

1. Workstation → *Edit → Virtual Network Editor → Change Settings* (admin).
2. Select **VMnet8** (type NAT):
   - Subnet IP `192.168.244.0`, Subnet mask `255.255.255.0`.
   - *NAT Settings…*: gateway `192.168.244.2`.
   - *DHCP Settings…*: start `192.168.244.128`, end `192.168.244.254`.
3. *Apply*. The host adapter "VMware Network Adapter VMnet8" becomes
   `192.168.244.1`.

Why NAT: every VM gets internet access (apt, Windows Update, TrueNAS updates)
through the gateway `.2`, while the VMs remain reachable from the host and from
each other. All VMs (ESXi, TrueNAS, and the VMs inside ESXi) are on this same
L2 segment.

> To use a different network (for example a host-only VMnet2), set `LAB_VMNET`,
> `LAB_SUBNET` and the IPs in `.env`. `New-LabVm.ps1` attaches the VMs to it.

## 1.4 Pre-flight check

```powershell
cd lab_02
powershell -ExecutionPolicy Bypass -File scripts\00-host-check.ps1
```

## Checkpoint

- `00-host-check.ps1` reports Workstation, ≥ 32 GB RAM, no Windows hypervisor,
  VMnet8 = 192.168.244.1, both ISOs present.

## Evidence

- `images/host-check.png`: output of `00-host-check.ps1`.
- `images/vmnet-editor.png`: Virtual Network Editor with VMnet8 = 192.168.244.0.
