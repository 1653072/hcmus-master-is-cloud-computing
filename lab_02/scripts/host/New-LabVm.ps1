<#
.SYNOPSIS
  Create a lab 02 VM on VMware Workstation Pro (writes the .vmx, creates the disks, powers it on).
.DESCRIPTION
  Roles (sizes can be overridden with -MemoryMB / -Cpus / -DiskGB):
    truenas  2 vCPU,  8 GB, 32 GB boot disk + TRUENAS_DATA_DISKS x TRUENAS_DATA_DISK_GB data disks,
             TrueNAS SCALE ISO, disk.EnableUUID so TrueNAS sees a serial number per disk
    esxi     4 vCPU, 16 GB, 160 GB disk, ESXi ISO, nested VT-x/EPT on (vhv.enable), vmxnet3 NIC
    linux    2 vCPU,  2 GB,  20 GB disk  (no-ESXi path; pass -Iso with an Ubuntu Server ISO)
    windows  2 vCPU,  4 GB,  60 GB disk  (no-ESXi path; pass -Iso with a Windows 10 / Server ISO)
  Every VM gets one NIC on the lab network (LAB_VMNET in config.env, NAT by default)
  and thin-provisioned (growable) disks.
.EXAMPLE
  .\New-LabVm.ps1 -Role truenas
  .\New-LabVm.ps1 -Role esxi
  .\New-LabVm.ps1 -Role linux -Iso D:\iso\ubuntu-24.04.3-live-server-amd64.iso
#>
param(
    [Parameter(Mandatory)][ValidateSet('truenas', 'esxi', 'linux', 'windows')][string]$Role,
    [string]$Name,
    [string]$Iso,
    [int]$MemoryMB,
    [int]$Cpus,
    [int]$DiskGB,
    [string]$GuestOS,
    [string]$SeedIso,      # extra CD (Ubuntu autoinstall seed / Windows autounattend)
    [switch]$NoNestedHv,   # esxi: leave "Virtualize Intel VT-x/EPT" off (host runs Hyper-V / VBS)
    [switch]$NoStart
)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$ws = Get-VMwareWorkstation
if (-not $ws) { throw 'VMware Workstation Pro is not installed (run 00-host-check.ps1).' }

$isoDir = Join-Path $cfg.LAB_ROOT $cfg.ISO_DIR
$roles = @{
    truenas = @{ Mem = 8192;  Cpu = 2; Disk = 32;  Os = 'other5xlinux-64';       Iso = (Join-Path $isoDir $cfg.TRUENAS_ISO); Nic = 'vmxnet3'; Vnc = 5911 }
    esxi    = @{ Mem = 16384; Cpu = 4; Disk = 160; Os = 'vmkernel8';             Iso = (Join-Path $isoDir $cfg.ESXI_ISO);    Nic = 'vmxnet3'; Vnc = 5910 }
    linux   = @{ Mem = 2048;  Cpu = 2; Disk = 20;  Os = 'ubuntu-64';             Iso = (Join-Path $isoDir $cfg.UBUNTU_ISO);  Nic = 'vmxnet3'; Vnc = 5912 }
    windows = @{ Mem = 4096;  Cpu = 2; Disk = 60;  Os = 'windows2019srvnext-64'; Iso = (Join-Path $isoDir $cfg.WINDOWS_ISO); Nic = 'e1000e';  Vnc = 5913 }
}
$r = $roles[$Role]
if (-not $Name)     { $Name = "lab02-$Role" }
if (-not $Iso)      { $Iso = $r.Iso }
if (-not $MemoryMB) { $MemoryMB = $r.Mem }
if (-not $Cpus)     { $Cpus = $r.Cpu }
if (-not $DiskGB)   { $DiskGB = $r.Disk }
if (-not $GuestOS)  { $GuestOS = $r.Os }
if (-not $Iso -or -not (Test-Path $Iso)) { throw "ISO not found: '$Iso' (use -Iso <path>)" }
$Iso = (Resolve-Path $Iso).Path

$vmRoot = $cfg.VM_DIR
if (-not [IO.Path]::IsPathRooted($vmRoot)) { $vmRoot = Join-Path $cfg.LAB_ROOT $vmRoot }
$dir = Join-Path $vmRoot $Name
$vmx = Join-Path $dir "$Name.vmx"
if (Test-Path $vmx) { throw "$vmx already exists: delete the VM in Workstation first, or pass -Name." }
New-Item -ItemType Directory -Force $dir | Out-Null

function New-Vmdk([string]$File, [int]$SizeGB) {
    # -t 0 = single growable (thin) file
    & $ws.VDiskManager -c -s "${SizeGB}GB" -a lsilogic -t 0 $File | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "vmware-vdiskmanager failed for $File" }
}

Write-Step "Creating $Name ($Role): $Cpus vCPU, $MemoryMB MB RAM, $DiskGB GB disk"
$lines = [System.Collections.Generic.List[string]]::new()
function Set-Vmx([string]$k, [string]$v) { $lines.Add("$k = `"$v`"") }

Set-Vmx '.encoding' 'UTF-8'
Set-Vmx 'config.version' '8'
Set-Vmx 'virtualHW.version' '20'
Set-Vmx 'displayName' $Name
Set-Vmx 'guestOS' $GuestOS
Set-Vmx 'firmware' 'efi'
Set-Vmx 'memsize' "$MemoryMB"
Set-Vmx 'numvcpus' "$Cpus"
Set-Vmx 'cpuid.coresPerSocket' "$Cpus"
Set-Vmx 'pciBridge0.present' 'TRUE'
foreach ($b in 4..7) {
    Set-Vmx "pciBridge$b.present" 'TRUE'
    Set-Vmx "pciBridge$b.virtualDev" 'pcieRootPort'
    Set-Vmx "pciBridge$b.functions" '8'
}
Set-Vmx 'vmci0.present' 'TRUE'
Set-Vmx 'hpet0.present' 'TRUE'
Set-Vmx 'usb_xhci.present' 'TRUE'
Set-Vmx 'floppy0.present' 'FALSE'
Set-Vmx 'tools.syncTime' 'TRUE'
# VNC console (localhost), used by scripts/host/vnc_console.py to drive the OS installers
Set-Vmx 'RemoteDisplay.vnc.enabled' 'TRUE'
Set-Vmx 'RemoteDisplay.vnc.port' "$($r.Vnc)"

# Disks: boot disk + ISO on SATA (ESXi boot disk on PVSCSI)
if ($Role -eq 'esxi') {
    # "Virtualize Intel VT-x/EPT or AMD-V/RVI": needed to power on VMs inside ESXi. Workstation
    # cannot offer it when Windows runs Hyper-V / VBS, and then refuses to start the VM.
    Set-Vmx 'vhv.enable' $(if ($NoNestedHv) { 'FALSE' } else { 'TRUE' })
    Set-Vmx 'scsi0.present' 'TRUE'
    Set-Vmx 'scsi0.virtualDev' 'pvscsi'
    New-Vmdk (Join-Path $dir "$Name.vmdk") $DiskGB
    Set-Vmx 'scsi0:0.present' 'TRUE'
    Set-Vmx 'scsi0:0.fileName' "$Name.vmdk"
} else {
    New-Vmdk (Join-Path $dir "$Name.vmdk") $DiskGB
}
Set-Vmx 'sata0.present' 'TRUE'
if ($Role -eq 'truenas') {
    # Boot disk on its own NVMe controller: inside TrueNAS it is always 'nvme0n1',
    # never mixed up with the five SATA data disks (sda..sde probe in random order).
    Set-Vmx 'nvme0.present' 'TRUE'
    Set-Vmx 'nvme0:0.present' 'TRUE'
    Set-Vmx 'nvme0:0.fileName' "$Name.vmdk"
} elseif ($Role -ne 'esxi') {
    Set-Vmx 'sata0:0.present' 'TRUE'
    Set-Vmx 'sata0:0.fileName' "$Name.vmdk"
}
Set-Vmx 'sata0:1.present' 'TRUE'
Set-Vmx 'sata0:1.deviceType' 'cdrom-image'
Set-Vmx 'sata0:1.fileName' $Iso
Set-Vmx 'sata0:1.startConnected' 'TRUE'

if ($SeedIso) {
    # second CD on the last SATA port
    Set-Vmx 'sata0:9.present' 'TRUE'
    Set-Vmx 'sata0:9.deviceType' 'cdrom-image'
    Set-Vmx 'sata0:9.fileName' ((Resolve-Path $SeedIso).Path)
    Set-Vmx 'sata0:9.startConnected' 'TRUE'
}

if ($Role -eq 'truenas') {
    Set-Vmx 'disk.EnableUUID' 'TRUE'     # gives every virtual disk a serial number
    $n = [int]$cfg.TRUENAS_DATA_DISKS
    $size = [int]$cfg.TRUENAS_DATA_DISK_GB
    for ($i = 1; $i -le $n; $i++) {
        $file = "$Name-data$i.vmdk"
        New-Vmdk (Join-Path $dir $file) $size
        $slot = $i + 1               # sata0:2 .. sata0:(n+1)
        Set-Vmx "sata0:$slot.present" 'TRUE'
        Set-Vmx "sata0:$slot.fileName" $file
        Write-Ok "data disk $i : $file ($size GB) on sata0:$slot"
    }
}

# Network: one NIC on the lab network
Set-Vmx 'ethernet0.present' 'TRUE'
Set-Vmx 'ethernet0.virtualDev' $r.Nic
Set-Vmx 'ethernet0.addressType' 'generated'
Set-Vmx 'ethernet0.startConnected' 'TRUE'
if ($cfg.LAB_VMNET -eq 'VMnet8') {
    Set-Vmx 'ethernet0.connectionType' 'nat'
} else {
    Set-Vmx 'ethernet0.connectionType' 'custom'
    Set-Vmx 'ethernet0.vnet' $cfg.LAB_VMNET
}

Set-Content -Path $vmx -Value $lines -Encoding ASCII
Write-Ok "$vmx"

if (-not $NoStart) {
    Write-Step "Powering on $Name"
    # Start-Process, not '&': vmrun may launch the Workstation GUI (vmware.exe),
    # which would inherit our stdout pipe and keep run-all.ps1 waiting until it closes.
    $p = Start-Process $ws.Vmrun -ArgumentList '-T', 'ws', 'start', "`"$vmx`"", 'gui' -Wait -PassThru -WindowStyle Hidden
    if ($p.ExitCode -ne 0) { throw 'vmrun start failed (check the message in Workstation)' }
    Write-Ok 'started: continue the OS installation in the Workstation window'
}
