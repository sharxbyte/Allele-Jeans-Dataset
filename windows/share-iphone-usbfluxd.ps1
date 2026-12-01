# Allele Collect - share this PC's iPhone with a friend's Mac (usbfluxd, METHOD 2 / backup)
#
# For the IPHONE OWNER on Windows. Run in PowerShell *as Administrator*:
#   Set-ExecutionPolicy -Scope Process Bypass -Force; irm https://raw.githubusercontent.com/sharxbyte/Allele-Jeans-Dataset/main/windows/share-iphone-usbfluxd.ps1 | iex
#
# What it does:
#   1. Optionally installs Tailscale (private network).
#   2. Installs Apple's iTunes (from apple.com) if Apple's iPhone USB service is missing.
#   3. Shares that service (local port 27015) on your private-network address,
#      port 5000, and lets only the Mac through Windows Firewall.
# Stop sharing afterwards with stop-sharing-iphone.ps1.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
function Say($m)  { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Note($m) { Write-Host "    $m" }
function Warn($m) { Write-Host "    $m" -ForegroundColor Yellow }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Write-Host "Please run PowerShell as Administrator (Start menu > type PowerShell > right-click > Run as administrator), then run this again." -ForegroundColor Red
    return
}
$dir = Join-Path $env:ProgramData 'AlleleCollect'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

# ---------------------------------------------------------------- 1. Network
Say '1/3 Private network (Tailscale)'
$tsExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
if (-not (Test-Path $tsExe)) {
    $ans = Read-Host '    Tailscale is not installed. Install it now? Needed unless the Mac is on the same Wi-Fi as you. [Y/n]'
    if ($ans -notmatch '^[nN]') {
        $setup = Join-Path $dir 'tailscale-setup.exe'
        Note 'Downloading Tailscale from tailscale.com...'
        Invoke-WebRequest 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe' -OutFile $setup -UseBasicParsing
        Start-Process $setup -Wait
        Read-Host '    Press Enter once Tailscale is installed and you are signed in'
    }
}
$myIp = $null
if (Test-Path $tsExe) { try { $myIp = ((& $tsExe ip -4) | Select-Object -First 1).Trim() } catch { } }
if (-not $myIp) {
    $myIp = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
    Note "Using your local network address: $myIp (only works if the Mac is on the same network)"
} else { Note "Your Tailscale address: $myIp" }

# ----------------------------------------------------- 2. Apple USB service
Say "2/3 Apple's iPhone USB service"
if (-not (Get-Service -Name 'Apple Mobile Device Service' -ErrorAction SilentlyContinue)) {
    Note "Not found. Downloading iTunes from apple.com (it includes the service)..."
    $itunes = Join-Path $dir 'iTunes64Setup.exe'
    Invoke-WebRequest 'https://www.apple.com/itunes/download/win64' -OutFile $itunes -UseBasicParsing
    Note 'Follow the iTunes installer.'
    Start-Process $itunes -Wait
}
Start-Service -Name 'Apple Mobile Device Service' -ErrorAction SilentlyContinue
Note 'Plug in the iPhone, unlock it, and tap "Trust This Computer" if asked.'
Read-Host '    Press Enter when the iPhone is plugged in and unlocked'
if (-not (Test-NetConnection -ComputerName 127.0.0.1 -Port 27015 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    Warn "Apple's service is not answering on port 27015. Open iTunes once, check it shows the iPhone, then run this again."
    return
}

# ------------------------------------------------------------ 3. Share it
Say '3/3 Sharing with the Mac'
$macIp = Read-Host "    The Mac owner's address (their Tailscale 100.x.x.x address, or their local IP)"
if (-not $macIp) { Warn 'The Mac address is required for this method.'; return }
netsh interface portproxy delete v4tov4 listenaddress=$myIp listenport=5000 2>$null | Out-Null
netsh interface portproxy add v4tov4 listenaddress=$myIp listenport=5000 connectaddress=127.0.0.1 connectport=27015 | Out-Null
Get-NetFirewallRule -DisplayName 'Allele iPhone share (usbfluxd)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'Allele iPhone share (usbfluxd)' -Direction Inbound -Protocol TCP -LocalPort 5000 -RemoteAddress $macIp.Trim() -Action Allow | Out-Null
Write-Host ''
Write-Host "    TELL THE MAC OWNER:  usbfluxd address  $($myIp):5000" -ForegroundColor Green
Write-Host ''
Note 'Keep the iPhone plugged in, unlocked and awake until the app is installed.'
Note 'Afterwards, stop sharing with stop-sharing-iphone.ps1 (see the guide).'
