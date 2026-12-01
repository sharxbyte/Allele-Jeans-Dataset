# Allele Collect - share this PC's iPhone with a friend's Mac (VirtualHere, METHOD 1)
#
# For the IPHONE OWNER on Windows. Run in PowerShell *as Administrator*:
#   Set-ExecutionPolicy -Scope Process Bypass -Force; irm https://raw.githubusercontent.com/sharxbyte/Allele-Jeans-Dataset/main/windows/share-iphone-virtualhere.ps1 | iex
#
# What it does:
#   1. Optionally installs Tailscale (private network between you and the Mac).
#   2. Downloads the VirtualHere USB Server from virtualhere.com (free for one device).
#   3. Allows the Mac (only) through Windows Firewall on VirtualHere's port 7575.
#   4. Starts VirtualHere and tells you the address to give the Mac owner.
# Stop sharing afterwards with stop-sharing-iphone.ps1 (see the guide).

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
Say '1/4 Private network (Tailscale)'
$tsExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
if (-not (Test-Path $tsExe)) {
    $ans = Read-Host '    Tailscale is not installed. Install it now? Needed unless the Mac is on the same Wi-Fi as you. [Y/n]'
    if ($ans -notmatch '^[nN]') {
        $setup = Join-Path $dir 'tailscale-setup.exe'
        Note 'Downloading Tailscale from tailscale.com...'
        Invoke-WebRequest 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe' -OutFile $setup -UseBasicParsing
        Note 'Follow the Tailscale installer, then sign in with the account the Mac owner invited you to.'
        Start-Process $setup -Wait
        Read-Host '    Press Enter once Tailscale is installed and you are signed in'
    }
}
$myIp = $null
if (Test-Path $tsExe) {
    try { $myIp = ((& $tsExe ip -4) | Select-Object -First 1).Trim() } catch { }
    if ($myIp) { Note "Your Tailscale address: $myIp" } else { Warn 'Tailscale is installed but not connected. Click its taskbar icon and sign in, then run this again.' }
}
if (-not $myIp) {
    $myIp = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
    Note "Using your local network address: $myIp (only works if the Mac is on the same network)"
}

# ----------------------------------------------------------- 2. VirtualHere
Say '2/4 VirtualHere USB Server (free for one device)'
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'vhusbdwinarmw64.exe' } else { 'vhusbdwinw64.exe' }
$vh = Join-Path $dir $arch
Note "Downloading https://www.virtualhere.com/sites/default/files/usbserver/$arch ..."
Invoke-WebRequest "https://www.virtualhere.com/sites/default/files/usbserver/$arch" -OutFile $vh -UseBasicParsing
Unblock-File $vh

# -------------------------------------------------------------- 3. Firewall
Say '3/4 Windows Firewall'
$macIp = Read-Host "    The Mac owner's address (their Tailscale 100.x.x.x address, or their local IP). Leave empty to allow any device on your private networks"
Get-NetFirewallRule -DisplayName 'Allele iPhone share (VirtualHere)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
$rule = @{ DisplayName = 'Allele iPhone share (VirtualHere)'; Direction = 'Inbound'; Protocol = 'TCP'; LocalPort = 7575; Action = 'Allow' }
if ($macIp) { $rule.RemoteAddress = $macIp.Trim() } else { $rule.Profile = 'Private' }
New-NetFirewallRule @rule | Out-Null
Note ('Port 7575 allowed ' + ($(if ($macIp) { "from $macIp only." } else { 'on private networks.' })))

# ----------------------------------------------------------------- 4. Start
Say '4/4 Starting VirtualHere'
Get-Process | Where-Object { $_.Path -eq $vh } | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Process $vh
Note 'A VirtualHere icon appears in the taskbar tray (bottom right; click ^ if hidden).'
Note 'If Windows asks to install a driver or to allow network access, allow it.'
Write-Host ''
Write-Host "    TELL THE MAC OWNER:  VirtualHere address  $($myIp):7575" -ForegroundColor Green
Write-Host ''
Note 'Now: plug the iPhone into this PC with its cable, unlock it, and keep it unlocked'
Note 'and awake until the app is installed. When the Mac connects, the iPhone may ask'
Note '"Trust This Computer?": tap Trust and enter your passcode.'
Note 'Afterwards, stop sharing with stop-sharing-iphone.ps1 (see the guide).'
