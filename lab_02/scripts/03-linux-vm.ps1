<#
.SYNOPSIS
  Requirement 2: a Linux VM on the lab network (Ubuntu Server 24.04, unattended install).
.DESCRIPTION
  1. Renders scripts\linux\autoinstall\user-data.tpl (static IP, user, SSH key, packages)
     and packs it with meta-data into a 'cidata' seed ISO (cloud-init NoCloud).
  2. Creates lab02-linux on Workstation with the Ubuntu ISO + the seed ISO, powers it on.
  3. Answers the installer's one confirmation prompt ("Continue with autoinstall?")
     over VNC; everything else comes from the seed.
  4. Waits until SSH answers on LINUX_IP, then logs in with the lab key.
  Skips everything that is already done.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$sec = Read-LabSecrets
$key = Get-LabSshKey
$target = "$($cfg.LINUX_USER)@$($cfg.LINUX_IP)"

Write-Step "Linux VM $target"
if (Test-LabSsh $target) {
    Write-Ok 'key login works: VM already installed'
} else {
    $vmx = Get-LabVmx 'linux'
    if (-not (Test-Path $vmx)) {
        Write-Step 'Rendering the autoinstall seed (cidata)'
        $openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
        if (-not $openssl) { $openssl = "$env:ProgramFiles\Git\usr\bin\openssl.exe" }
        $hash = ($sec.LINUX_PASSWORD | & $openssl passwd -6 -stdin).Trim()
        $values = @{} + $cfg
        $values.LINUX_PASSWORD_HASH = $hash
        $values.LAB_SSH_PUBKEY = $key.Public
        $seedDir = Join-Path (Get-LabStateDir) 'seed-linux'
        New-Item -ItemType Directory -Force $seedDir | Out-Null
        $utf8 = New-Object Text.UTF8Encoding $false
        $userData = (Expand-LabTemplate (Join-Path $cfg.LAB_ROOT 'scripts\linux\autoinstall\user-data.tpl') $values) -replace "`r`n", "`n"
        [IO.File]::WriteAllText((Join-Path $seedDir 'user-data'), $userData, $utf8)
        [IO.File]::WriteAllText((Join-Path $seedDir 'meta-data'), "instance-id: linux-vm`nlocal-hostname: linux-vm`n", $utf8)
        $seedIso = Join-Path (Get-LabStateDir) 'seed-linux.iso'
        & python (Join-Path $cfg.LAB_ROOT 'scripts\host\make_iso.py') $seedDir $seedIso 'cidata'
        if ($LASTEXITCODE -ne 0) { throw 'make_iso.py failed' }

        & (Join-Path $cfg.LAB_ROOT 'scripts\host\New-LabVm.ps1') -Role linux -SeedIso $seedIso

        Write-Step 'Answering "Continue with autoinstall? (yes|no)" on the console'
        # The seed comes from cloud-init (cidata), so subiquity asks for confirmation
        # once it has started (~1-3 min after boot). Answer a few times; extra 'yes'
        # lines typed while the install runs are ignored.
        Invoke-Vnc 'linux' @('wait 90', 'type yes', 'keys enter', 'wait 60', 'type yes', 'keys enter',
                             'wait 60', 'type yes', 'keys enter')
        Write-Ok 'installer started (about 10-20 min, it downloads security updates)'
    }
    Wait-LabSsh $target 3600 'Ubuntu autoinstall + reboot (key login to linux-vm)'
}

Write-Step 'Logging in with the lab key'
Invoke-LabSsh $target 'hostnamectl --static; . /etc/os-release; echo $PRETTY_NAME; hostname -I; sudo -n true && echo sudo-ok'
Write-Ok "linux-vm ready at $($cfg.LINUX_IP)"
