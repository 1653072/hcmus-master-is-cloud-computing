<#
.SYNOPSIS
  Pre-flight check of the physical Windows host for lab 02.
.DESCRIPTION
  Reports, without changing anything:
  - VMware Workstation Pro install, version, vmrun and vmware-vdiskmanager
  - CPU, RAM and free disk space against the lab's needs
  - Hyper-V / Virtualization-Based Security, which prevent running ESXi nested in Workstation
  - the subnet of the lab network (VMnet8 by default)
  - the installer ISOs in docs\ggDriveSoftware
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$problems = 0

Write-Step 'VMware Workstation Pro'
$ws = Get-VMwareWorkstation
if ($ws) {
    Write-Ok "installed in $($ws.Path) (version $($ws.Version))"
    Write-Ok "vmrun: $($ws.Vmrun)"
    Write-Ok "vmware-vdiskmanager: $($ws.VDiskManager)"
} else {
    Write-Fail 'not found: install VMware Workstation Pro (free for personal use) from support.broadcom.com'
    $problems++
}

Write-Step 'CPU, memory, disk'
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$ramGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
Write-Ok "$($cpu.Name.Trim()), $($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads"
if ($ramGb -ge 32) { Write-Ok "$ramGb GB RAM (enough for ESXi 16 GB + TrueNAS 8 GB)" }
elseif ($ramGb -ge 16) { Write-Warn "$ramGb GB RAM: skip ESXi and run the Windows/Linux VMs directly on Workstation" }
else { Write-Fail "$ramGb GB RAM: too little for this lab"; $problems++ }
$vmDir = $cfg.VM_DIR
if (-not [IO.Path]::IsPathRooted($vmDir)) { $vmDir = Join-Path $cfg.LAB_ROOT $vmDir }
$drive = (Split-Path -Qualifier $vmDir).TrimEnd(':')
$free = [math]::Round((Get-PSDrive $drive).Free / 1GB)
if ($free -ge 150) { Write-Ok "$free GB free on ${drive}: (VM folder $vmDir)" }
else { Write-Warn "$free GB free on ${drive}: thin disks start small, but plan for ~150 GB" }

Write-Step 'Nested virtualization (needed to run ESXi inside Workstation)'
$hv = (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
$dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue
$vbs = $dg -and $dg.VirtualizationBasedSecurityStatus -eq 2
if ($hv -or $vbs) {
    Write-Warn 'A Windows hypervisor is running (Hyper-V, WSL2, Windows Sandbox, Memory Integrity or VBS).'
    Write-Warn 'Workstation then runs on top of it and cannot pass VT-x/EPT to a guest: ESXi itself'
    Write-Warn 'still installs and runs (step 11 creates it without nested VT-x), but cannot power on VMs.'
    Write-Warn 'So the Windows and Linux VMs run directly on Workstation. To run them inside ESXi,'
    Write-Warn 'turn the Windows hypervisor off (guides\01-host-setup.md, "Turn off Hyper-V / VBS").'
} else {
    Write-Ok 'no Windows hypervisor running: "Virtualize Intel VT-x/EPT or AMD-V/RVI" will work'
}

Write-Step "Lab network $($cfg.LAB_VMNET) (expected $($cfg.LAB_SUBNET)/$($cfg.LAB_PREFIX))"
$adapter = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object InterfaceAlias -like "*$($cfg.LAB_VMNET)"
if ($adapter) {
    $prefix = ($cfg.LAB_SUBNET -split '\.')[0..2] -join '.'
    if ($adapter.IPAddress -like "$prefix.*") { Write-Ok "host adapter $($adapter.InterfaceAlias) = $($adapter.IPAddress)" }
    else { Write-Warn "host adapter $($adapter.InterfaceAlias) = $($adapter.IPAddress): change the subnet in Virtual Network Editor"; $problems++ }
} else {
    Write-Warn "no host adapter for $($cfg.LAB_VMNET) (Workstation not installed, or the network does not exist yet)"
}

Write-Step 'Installer ISOs'
$isoDir = Join-Path $cfg.LAB_ROOT $cfg.ISO_DIR
foreach ($iso in @($cfg.TRUENAS_ISO, $cfg.ESXI_ISO)) {
    $p = Join-Path $isoDir $iso
    if (Test-Path $p) { Write-Ok "$iso ($([math]::Round((Get-Item $p).Length / 1GB, 2)) GB)" }
    else { Write-Fail "missing $p"; $problems++ }
}
Write-Warn 'Bring your own Windows ISO (Windows 10 / Server 2022 evaluation) and Ubuntu Server 24.04 ISO.'

Write-Host ''
if ($problems -eq 0) { Write-Ok 'host is ready' } else { Write-Fail "$problems problem(s) to fix first" }
