<#
.SYNOPSIS
  Requirement 2: a Windows VM on the lab network (Windows Server 2022 Evaluation, unattended).
.DESCRIPTION
  1. Renders scripts\windows\unattend\autounattend.xml.tpl and firstlogon.ps1.tpl
     (Administrator password, static IP, OpenSSH server, lab host key) into a seed ISO.
  2. Creates lab02-windows on Workstation with the Windows ISO + seed ISO, powers it on,
     and presses a key over VNC for "Press any key to boot from CD or DVD".
  3. Windows Setup finds autounattend.xml on the seed CD and installs without questions;
     at first logon firstlogon.ps1 sets the IP and starts sshd.
  4. Waits until a key login as Administrator works.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$key = Get-LabSshKey
$target = "Administrator@$($cfg.WINDOWS_IP)"

Write-Step "Windows VM $target"
if (Test-LabSsh $target) {
    Write-Ok 'key login works: VM already installed'
} else {
    $vmx = Get-LabVmx 'windows'
    if (-not (Test-Path $vmx)) {
        Write-Step 'Rendering autounattend.xml + firstlogon.ps1'
        $values = @{} + $cfg
        $values.WINDOWS_ADMIN_PASSWORD = $sec.WINDOWS_ADMIN_PASSWORD
        $values.LAB_SSH_PUBKEY = $key.Public
        $seedDir = Join-Path (Get-LabStateDir) 'seed-windows'
        New-Item -ItemType Directory -Force $seedDir | Out-Null
        $utf8 = New-Object Text.UTF8Encoding $false
        $tpl = Join-Path $cfg.LAB_ROOT 'scripts\windows\unattend'
        [IO.File]::WriteAllText((Join-Path $seedDir 'autounattend.xml'), (Expand-LabTemplate "$tpl\autounattend.xml.tpl" $values), $utf8)
        [IO.File]::WriteAllText((Join-Path $seedDir 'firstlogon.ps1'), (Expand-LabTemplate "$tpl\firstlogon.ps1.tpl" $values), $utf8)
        $seedIso = Join-Path (Get-LabStateDir) 'seed-windows.iso'
        & python (Join-Path $cfg.LAB_ROOT 'scripts\host\make_iso.py') $seedDir $seedIso 'LAB02WIN'
        if ($LASTEXITCODE -ne 0) { throw 'make_iso.py failed' }

        & (Join-Path $cfg.LAB_ROOT 'scripts\host\New-LabVm.ps1') -Role windows -SeedIso $seedIso

        Write-Step 'Pressing a key for "Press any key to boot from CD or DVD"'
        $keys = @()
        1..12 | ForEach-Object { $keys += 'wait 1'; $keys += 'keys enter' }
        Invoke-Vnc 'windows' $keys
        Write-Ok 'Windows Setup started (about 20-40 min including OpenSSH install)'
    }
    Wait-LabSsh $target 5400 'Windows unattended install + first logon (key login to win-vm)'
}

Write-Step 'Logging in with the lab key'
Invoke-LabSsh $target '$env:COMPUTERNAME; (Get-CimInstance Win32_OperatingSystem).Caption; (Get-NetIPAddress -AddressFamily IPv4 | Where-Object IPAddress -notlike ''127.*'').IPAddress'
Write-Ok "win-vm ready at $($cfg.WINDOWS_IP)"
