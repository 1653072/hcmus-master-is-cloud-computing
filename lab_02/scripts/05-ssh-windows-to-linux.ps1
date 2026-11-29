<#
.SYNOPSIS
  Requirement 2: SSH from the Windows VM (SSH client) to the Linux VM (SSH server).
.DESCRIPTION
  1. Copies config.env, .env and scripts\ to both VMs (Linux ~/lab_02, Windows C:\lab02).
  2. Linux:   scripts/linux/05-setup-linux-vm.sh     (sshd enabled, NFS/iSCSI clients)
     Windows: scripts\windows\05-setup-windows-vm.ps1 (OpenSSH client, ping rule, port checks)
  3. Creates the Windows user's SSH key on win-vm and installs its public key on
     linux-vm (same thing 05-ssh-to-linux.ps1 -CopyKey does interactively).
  4. On win-vm runs scripts\windows\05-ssh-to-linux.ps1: ssh from Windows to Linux.
#>
. "$PSScriptRoot\lib\LabConfig.ps1"
$cfg = Read-LabConfig
$lin = "$($cfg.LINUX_USER)@$($cfg.LINUX_IP)"
$win = "Administrator@$($cfg.WINDOWS_IP)"
$root = $cfg.LAB_ROOT
$files = @((Join-Path $root 'config.env'), (Join-Path $root 'scripts'))
if (Test-Path (Join-Path $root '.env')) { $files += (Join-Path $root '.env') }

Write-Step "Copying the lab scripts to ${lin}:~/lab_02 and ${win}:C:\lab02"
Invoke-LabSsh $lin 'rm -rf ~/lab_02 && mkdir -p ~/lab_02'
Copy-LabFiles $files "${lin}:lab_02/"
Invoke-LabSsh $lin 'find ~/lab_02 -name "*.sh" -exec sed -i "s/\r$//" {} + ; sed -i "s/\r$//" ~/lab_02/config.env ~/lab_02/.env 2>/dev/null; true'
Invoke-LabSsh $win 'Remove-Item C:\lab02 -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory C:\lab02 | Out-Null'
Copy-LabFiles $files "${win}:C:/lab02/"
Write-Ok 'copied'

Write-Step 'Linux VM: 05-setup-linux-vm.sh (SSH server side)'
Invoke-LabSsh $lin 'sudo bash ~/lab_02/scripts/linux/05-setup-linux-vm.sh'

Write-Step 'Windows VM: 05-setup-windows-vm.ps1 (SSH client side)'
Invoke-LabSsh $win 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\lab02\scripts\windows\05-setup-windows-vm.ps1'

Write-Step 'Windows user key -> Linux authorized_keys'
$pub = Invoke-LabSsh $win 'if (-not (Test-Path $env:USERPROFILE\.ssh\id_ed25519)) { New-Item -ItemType Directory -Force $env:USERPROFILE\.ssh | Out-Null; cmd /c "ssh-keygen -q -t ed25519 -f %USERPROFILE%\.ssh\id_ed25519 -N """" -C Administrator@WIN-VM" }; Get-Content $env:USERPROFILE\.ssh\id_ed25519.pub'
$pub = ($pub | Where-Object { $_ -like 'ssh-ed25519 *' } | Select-Object -Last 1)
if (-not $pub) { throw 'could not read the Windows user public key' }
Invoke-LabSsh $lin "umask 077; mkdir -p ~/.ssh; grep -qxF '$pub' ~/.ssh/authorized_keys || echo '$pub' >> ~/.ssh/authorized_keys"
Write-Ok "installed: $pub"

Write-Step 'win-vm: 05-ssh-to-linux.ps1 (Windows = SSH client -> Linux = SSH server)'
Invoke-LabSsh $win 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\lab02\scripts\windows\05-ssh-to-linux.ps1'
Write-Step 'linux-vm: who is logged in / sshd log'
Invoke-LabSsh $lin "sudo journalctl -u ssh --no-pager -n 50 | grep -E 'Accepted publickey' | grep '$($cfg.WINDOWS_IP)' | tail -3"
