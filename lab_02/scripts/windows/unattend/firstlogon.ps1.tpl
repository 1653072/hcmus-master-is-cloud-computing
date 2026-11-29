# First logon of win-vm (run once by autounattend.xml as Administrator).
# Rendered by scripts\04-windows-vm.ps1. Log: C:\lab02-firstlogon.log
$ErrorActionPreference = 'Continue'
Start-Transcript -Path C:\lab02-firstlogon.log -Append
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# 1. Static IP on the lab network
$nic = Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | Select-Object -First 1
Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false
New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress '${WINDOWS_IP}' -PrefixLength ${LAB_PREFIX} -DefaultGateway '${LAB_GATEWAY}'
Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses '${LAB_DNS}'
Set-NetConnectionProfile -InterfaceIndex $nic.ifIndex -NetworkCategory Private -ErrorAction SilentlyContinue

# 2. Quality of life: no Server Manager pop-up, allow ping
Get-ScheduledTask -TaskName ServerManager -ErrorAction SilentlyContinue | Disable-ScheduledTask | Out-Null
New-NetFirewallRule -Name 'Lab02-ICMPv4-In' -DisplayName 'Lab 02 - allow ping' -Protocol ICMPv4 -IcmpType 8 -Direction Inbound -Action Allow -ErrorAction SilentlyContinue | Out-Null

# 3. OpenSSH server, so the lab host can run the Windows-side scripts remotely
for ($i = 0; $i -lt 30 -and -not (Test-Connection '${LAB_GATEWAY}' -Count 1 -Quiet); $i++) { Start-Sleep 2 }
$ok = $false
try {
    Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' -ErrorAction Stop | Out-Null
    $ok = [bool](Get-Service sshd -ErrorAction SilentlyContinue)
} catch { Write-Output "Add-WindowsCapability failed: $_" }
if (-not $ok) {
    # Fallback: Win32-OpenSSH MSI from GitHub
    $rel = Invoke-RestMethod 'https://api.github.com/repos/PowerShell/Win32-OpenSSH/releases/latest' -UseBasicParsing
    $msi = ($rel.assets | Where-Object name -like '*Win64*.msi' | Select-Object -First 1).browser_download_url
    Invoke-WebRequest $msi -OutFile C:\Windows\Temp\openssh.msi -UseBasicParsing
    Start-Process msiexec.exe -ArgumentList '/i C:\Windows\Temp\openssh.msi /qn' -Wait
}
Set-Service sshd -StartupType Automatic
Start-Service sshd
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Protocol TCP -LocalPort 22 -Direction Inbound -Action Allow | Out-Null
}
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -PropertyType String -Force | Out-Null

# 4. Lab host key for the Administrator account
$ak = 'C:\ProgramData\ssh\administrators_authorized_keys'
Set-Content -Path $ak -Value '${LAB_SSH_PUBKEY}' -Encoding ascii
icacls.exe $ak /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
Restart-Service sshd

Write-Output 'lab02 firstlogon done'
Stop-Transcript
