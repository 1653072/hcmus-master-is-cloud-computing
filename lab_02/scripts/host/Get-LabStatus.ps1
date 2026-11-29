<#
.SYNOPSIS
  Show the state of the lab: running Workstation VMs and which lab services answer on the network.
.DESCRIPTION
  Run it on the host (or on the Windows VM). Read-only.
#>
. "$PSScriptRoot\..\lib\LabConfig.ps1"
$cfg = Read-LabConfig

$ws = Get-VMwareWorkstation
if ($ws) {
    Write-Step 'Running VMs on this Workstation'
    & $ws.Vmrun -T ws list | ForEach-Object { "    $_" }
}

Write-Step "Lab network $($cfg.LAB_SUBNET)/$($cfg.LAB_PREFIX)"
$checks = @(
    @{ Name = 'ESXi       Host Client (HTTPS)'; Host = $cfg.ESXI_IP;    Port = 443 },
    @{ Name = 'vCenter    (optional)';          Host = $cfg.VCENTER_IP; Port = 443 },
    @{ Name = 'TrueNAS    web UI';              Host = $cfg.TRUENAS_IP; Port = 80 },
    @{ Name = 'TrueNAS    SMB';                 Host = $cfg.TRUENAS_IP; Port = 445 },
    @{ Name = 'TrueNAS    NFS';                 Host = $cfg.TRUENAS_IP; Port = 2049 },
    @{ Name = 'TrueNAS    iSCSI';               Host = $cfg.TRUENAS_IP; Port = 3260 },
    @{ Name = 'Linux VM   SSH';                 Host = $cfg.LINUX_IP;   Port = 22 },
    @{ Name = 'Windows VM SMB (file sharing)';  Host = $cfg.WINDOWS_IP; Port = 445 }
)
foreach ($c in $checks) {
    $state = if (Test-TcpPort $c.Host $c.Port 1500) { 'open' } else { '-' }
    $line = '    {0,-32} {1,-15} :{2,-5} {3}' -f $c.Name, $c.Host, $c.Port, $state
    if ($state -eq 'open') { Write-Host $line -ForegroundColor Green } else { Write-Host $line -ForegroundColor DarkGray }
}
Write-Host ''
Write-Host "    SMB   \\$($cfg.TRUENAS_IP)\$($cfg.SMB_SHARE)   ($($cfg.SMB_PATH))"
Write-Host "    NFS   $($cfg.TRUENAS_IP):$($cfg.NFS_PATH)"
Write-Host "    iSCSI $($cfg.TRUENAS_IP):3260  target ...:$($cfg.ISCSI_NAME) (or $($cfg.GROUP_NO)-block)"
