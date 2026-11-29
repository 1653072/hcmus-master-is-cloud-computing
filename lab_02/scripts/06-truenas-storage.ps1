<#
.SYNOPSIS
  Requirement 5: RAID on TrueNAS + SMB share <group>_smb, NFS share <group>_nfs,
  iSCSI share <group>_block.
.DESCRIPTION
  Copies scripts/truenas/06-setup-storage.sh + config.env + .env to TrueNAS and runs it with
  sudo (SMB_PASSWORD from .state\secrets.env). See 06-setup-storage.sh for the details.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$target = "truenas_admin@$($cfg.TRUENAS_IP)"

$tmp = Join-Path (Get-LabStateDir) 'truenas-upload'
New-Item -ItemType Directory -Force $tmp | Out-Null
foreach ($pair in @(@('scripts\truenas\06-setup-storage.sh', '06-setup-storage.sh'), @('config.env', 'config.env'), @('.env', '.env'))) {
    $src = Join-Path $cfg.LAB_ROOT $pair[0]
    if (-not (Test-Path $src)) { continue }
    $text = [IO.File]::ReadAllText($src) -replace "`r`n", "`n"
    [IO.File]::WriteAllText((Join-Path $tmp $pair[1]), $text, (New-Object Text.UTF8Encoding $false))
}
Write-Step "Uploading 06-setup-storage.sh to $target"
Invoke-LabSsh $target 'rm -rf /tmp/lab02; mkdir -p /tmp/lab02'
Copy-LabFiles (Get-ChildItem $tmp -File -Force).FullName "${target}:/tmp/lab02/"

Write-Step 'Running 06-setup-storage.sh on TrueNAS'
Invoke-LabSsh $target "sudo -n env SMB_PASSWORD='$($sec.SMB_PASSWORD)' bash /tmp/lab02/06-setup-storage.sh 2>&1"
