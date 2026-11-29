<#
.SYNOPSIS
  Copy scripts\truenas\06-setup-storage.sh and config.env to TrueNAS over SSH and run it with sudo.
.DESCRIPTION
  Needs the SSH service on TrueNAS: System > Services > SSH > enable + start, and in its
  settings allow password login for the admin user (truenas_admin by default).
  Without SSH you can instead paste the script into System > Shell in the TrueNAS web UI.
.EXAMPLE
  .\Invoke-TrueNasSetup.ps1
  .\Invoke-TrueNasSetup.ps1 -User truenas_admin -Server 192.168.50.20
#>
param(
    [string]$User = 'truenas_admin',
    [string]$Server
)
. "$PSScriptRoot\..\lib\LabConfig.ps1"
$cfg = Read-LabConfig
if (-not $Server) { $Server = $cfg.TRUENAS_IP }
if (-not (Test-TcpPort $Server 22)) { throw "SSH on $Server`:22 is closed: enable the SSH service in the TrueNAS UI." }

$tmp = Join-Path $env:TEMP 'lab02-truenas'
New-Item -ItemType Directory -Force $tmp | Out-Null
# Unix line endings, otherwise bash on TrueNAS fails on the \r characters.
foreach ($pair in @(@("$($cfg.LAB_ROOT)\scripts\truenas\06-setup-storage.sh", '06-setup-storage.sh'),
                    @("$($cfg.LAB_ROOT)\config.env", 'config.env'),
                    @("$($cfg.LAB_ROOT)\.env", '.env'))) {
    if (-not (Test-Path $pair[0])) { continue }
    $text = [IO.File]::ReadAllText($pair[0]) -replace "`r`n", "`n"
    [IO.File]::WriteAllText((Join-Path $tmp $pair[1]), $text, (New-Object Text.UTF8Encoding $false))
}

Write-Step "Copying the setup script to $User@$Server`:/tmp/lab02"
& ssh -o StrictHostKeyChecking=accept-new "$User@$Server" 'mkdir -p /tmp/lab02'
& scp -q (Get-ChildItem $tmp -File -Force).FullName "$User@${Server}:/tmp/lab02/"
if ($LASTEXITCODE -ne 0) { throw 'scp failed' }

Write-Step 'Running 06-setup-storage.sh on TrueNAS (sudo asks for the admin password)'
& ssh -t "$User@$Server" 'sudo bash /tmp/lab02/06-setup-storage.sh'
if ($LASTEXITCODE -ne 0) { throw "06-setup-storage.sh exited with $LASTEXITCODE" }
Write-Ok 'TrueNAS storage configured'
