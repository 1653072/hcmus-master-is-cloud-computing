<#
.SYNOPSIS
  Requirement 2: 1 hypervisor + 1 network.
.DESCRIPTION
  Shows the hypervisor (VMware Workstation Pro: version, running VMs) and the lab network (VMnet8: host
  adapter, NAT gateway, DHCP range), which every lab VM is attached to.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig

$ws = Get-VMwareWorkstation
if (-not $ws) { throw 'VMware Workstation Pro is not installed' }
Write-Step 'Hypervisor'
Write-Ok "VMware Workstation Pro $($ws.Version) (type 2 hypervisor, WHP backend when Hyper-V is on)"

Write-Step "Network $($cfg.LAB_VMNET) = $($cfg.LAB_SUBNET)/$($cfg.LAB_PREFIX)"
$a = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object InterfaceAlias -like "*$($cfg.LAB_VMNET)"
if (-not $a) { throw "no host adapter for $($cfg.LAB_VMNET)" }
Write-Ok "host adapter $($a.InterfaceAlias) = $($a.IPAddress)/$($a.PrefixLength)"
$nat = Get-Content 'C:\ProgramData\VMware\vmnetnat.conf' -ErrorAction SilentlyContinue | Select-String '^ip\s*=' | Select-Object -First 1
if ($nat) { Write-Ok "NAT gateway: $(($nat.Line -split '=')[1].Trim())" }
$svc = Get-Service 'VMware NAT Service', 'VMnetDHCP' -ErrorAction SilentlyContinue
$svc | ForEach-Object { Write-Ok "$($_.DisplayName): $($_.Status)" }

Write-Step 'IP plan'
@(
    @('Host (VMnet8 adapter)', $a.IPAddress), @('NAT gateway / DNS', $cfg.LAB_GATEWAY),
    @('TrueNAS', $cfg.TRUENAS_IP), @('linux-vm', $cfg.LINUX_IP), @('win-vm', $cfg.WINDOWS_IP)
) | ForEach-Object { '    {0,-24} {1}' -f $_[0], $_[1] }
