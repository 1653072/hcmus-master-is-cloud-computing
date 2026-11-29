<#
.SYNOPSIS
  Power off and delete a lab 02 VM (all its files), e.g. to redo an install.
.EXAMPLE
  .\Remove-LabVm.ps1 -Role windows
  .\Remove-LabVm.ps1 -Role truenas,linux,windows     # remove the whole lab
#>
param([Parameter(Mandatory)][string[]]$Role)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
# 'powershell -File' passes "a,b,c" as one string: split it here.
$Role = $Role -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
foreach ($r in $Role) { if ($r -notin 'truenas', 'esxi', 'linux', 'windows') { throw "unknown role '$r'" } }
$ws = Get-VMwareWorkstation
foreach ($r in $Role) {
    $vmx = Get-LabVmx $r
    if (-not (Test-Path $vmx)) { Write-Ok "$r : no VM"; continue }
    Write-Step "Removing lab02-$r"
    foreach ($cmd in @(@('stop', $vmx, 'hard'), @('deleteVM', $vmx))) {
        # vmrun can block on a Workstation dialog: never wait more than 60 s
        $job = Start-Job { param($exe, $a) & $exe -T ws @a 2>&1 } -ArgumentList $ws.Vmrun, $cmd
        if (-not (Wait-Job $job -Timeout 60)) { Stop-Job $job; Write-Warn "vmrun $($cmd[0]) timed out (answer the dialog in Workstation?)" }
        Receive-Job $job -ErrorAction SilentlyContinue | Out-Null
        Remove-Job $job -Force
    }
    $dir = Split-Path $vmx
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path $dir) { Write-Warn "could not delete $dir (close the VM tab in Workstation)" } else { Write-Ok "deleted $dir" }
}
