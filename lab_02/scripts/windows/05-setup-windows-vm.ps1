<#
.SYNOPSIS
  Prepare the Windows VM for lab 02 (run as administrator on the Windows VM).
.DESCRIPTION
  - Installs the OpenSSH client if it is missing (SSH client role of the lab).
  - Allows ping (ICMPv4 echo) so the other VMs can check connectivity.
  - Optionally sets the static lab IP (-Static).
  - Checks that the Linux VM (SSH :22) and TrueNAS (SMB :445, NFS :2049, iSCSI :3260) are reachable.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\05-setup-windows-vm.ps1 -Static
#>
param([switch]$Static)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
Assert-Admin
$cfg = Read-LabConfig

Write-Step 'OpenSSH client'
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Client*' | Select-Object -First 1
if ($cap -and $cap.State -ne 'Installed') {
    Add-WindowsCapability -Online -Name $cap.Name | Out-Null
    Write-Ok "installed $($cap.Name)"
} else {
    Write-Ok 'already installed'
}
# cmd does the 2>&1: in Windows PowerShell 5.1 a redirected native stderr line
# becomes an error record, which ErrorActionPreference=Stop turns into a failure.
Write-Ok ((cmd /c 'ssh -V 2>&1') | Out-String).Trim()

Write-Step 'Allow ping (ICMPv4 echo request)'
if (-not (Get-NetFirewallRule -Name 'Lab02-ICMPv4-In' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'Lab02-ICMPv4-In' -DisplayName 'Lab 02 - allow ping' -Protocol ICMPv4 -IcmpType 8 -Direction Inbound -Action Allow | Out-Null
}
Write-Ok 'firewall rule Lab02-ICMPv4-In'

if ($Static) {
    Write-Step "Static IP $($cfg.WINDOWS_IP)/$($cfg.LAB_PREFIX)"
    $nic = Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | Select-Object -First 1
    if (-not $nic) { throw 'no connected network adapter' }
    Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
    New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $cfg.WINDOWS_IP -PrefixLength ([int]$cfg.LAB_PREFIX) -DefaultGateway $cfg.LAB_GATEWAY | Out-Null
    Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $cfg.LAB_DNS
    Write-Ok "$($nic.Name) = $($cfg.WINDOWS_IP)"
}

Write-Step 'Connectivity'
$checks = @(
    @{ Name = 'Linux VM  SSH'; Host = $cfg.LINUX_IP;   Port = 22 },
    @{ Name = 'TrueNAS   SMB'; Host = $cfg.TRUENAS_IP; Port = 445 },
    @{ Name = 'TrueNAS   NFS'; Host = $cfg.TRUENAS_IP; Port = 2049 },
    @{ Name = 'TrueNAS iSCSI'; Host = $cfg.TRUENAS_IP; Port = 3260 }
)
foreach ($c in $checks) {
    if (Test-TcpPort $c.Host $c.Port) { Write-Ok "$($c.Name)  $($c.Host):$($c.Port)" }
    else { Write-Warn "$($c.Name)  $($c.Host):$($c.Port) not reachable (service not set up yet?)" }
}
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' } |
    Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
