<#
.SYNOPSIS
  Pocket NAS demo for Windows: one command to start a polished, safe, repeatable demo.

.DESCRIPTION
  scripts\demo.ps1            build if needed, create sample media, start, seed, print cheat sheet
  scripts\demo.ps1 -Reset     stop the demo server and wipe ONLY the demo folders
  scripts\demo.ps1 -Lan       listen on the Wi-Fi too, so a phone or Mac app can connect
  scripts\demo.ps1 -Open      open the web UI in your browser when ready

  Environment: PORT (default 8787), POCKET_NAS_DEMO_DIR (advanced, see docs/demo.md).
  The demo uses a throwaway data folder and generated media under .demo\ in this
  repository. Your real data\ folder and your real media are never read or written.

  If scripts are blocked:  powershell -ExecutionPolicy Bypass -File scripts\demo.ps1
#>
[CmdletBinding()]
param(
  [switch]$Reset,
  [switch]$Lan,
  [switch]$Open
)

$ErrorActionPreference = 'Stop'

$DemoUser = 'demo'
$DemoPassword = 'pocket-demo-2026'
$MarkerName = '.pocket-nas-demo'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path.TrimEnd('\', '/')
$Port = if ($env:PORT) { $env:PORT } else { '8787' }
$IsWin = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
$Sep = [System.IO.Path]::DirectorySeparatorChar
$Cmp = if ($IsWin) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }

function Say($m)  { Write-Host $m }
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "  [ok] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!] $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "Error: $m" -ForegroundColor Red; exit 1 }

if ($Port -notmatch '^\d+$' -or [int]$Port -lt 1 -or [int]$Port -gt 65535) {
  Fail "PORT must be a number between 1 and 65535 (got '$Port')."
}

# ---------- demo folder safety ----------

$RawDemoDir = if ($env:POCKET_NAS_DEMO_DIR) { $env:POCKET_NAS_DEMO_DIR } else { Join-Path $RepoRoot '.demo' }
$DemoDir = [System.IO.Path]::GetFullPath($RawDemoDir).TrimEnd('\', '/')
$TempReal = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
$DefaultDemo = Join-Path $RepoRoot '.demo'

$allowed = $false
if ([string]::Equals($DemoDir, $DefaultDemo, $Cmp)) {
  $allowed = $true
} elseif ([string]::Equals([System.IO.Path]::GetDirectoryName($DemoDir), $TempReal, $Cmp) -and
          ([System.IO.Path]::GetFileName($DemoDir)).StartsWith('pocket-nas-demo', $Cmp)) {
  $allowed = $true
}
if (-not $allowed) {
  Fail "Refusing to use $DemoDir as the demo folder.`n       It must be $DefaultDemo, or a folder named pocket-nas-demo* directly inside $TempReal."
}

$DataDir = Join-Path $DemoDir 'data'
$MediaDir = Join-Path $DemoDir 'media'
$LogFile = Join-Path $DemoDir 'server.log'
$ErrFile = Join-Path $DemoDir 'server.err.log'
$PidFile = Join-Path $DemoDir 'server.pid'
$Marker = Join-Path $DemoDir $MarkerName

function Assert-DemoDirIsOurs {
  if (-not (Test-Path -LiteralPath $DemoDir)) { return }
  $hasMarker = Test-Path -LiteralPath $Marker
  $items = @(Get-ChildItem -LiteralPath $DemoDir -Force -ErrorAction SilentlyContinue)
  if (-not $hasMarker -and $items.Count -gt 0) {
    Fail "$DemoDir exists, is not empty and is not a Pocket NAS demo folder. Not touching it."
  }
}

# Remove one path, only if it sits directly inside the demo folder.
function Remove-DemoPath([string]$p) {
  if ([string]::IsNullOrWhiteSpace($p)) { throw 'Refusing to remove an empty path.' }
  $full = [System.IO.Path]::GetFullPath($p)
  if (-not $full.StartsWith($DemoDir + $Sep, $Cmp)) { throw "Refusing to remove $full (outside the demo folder)." }
  if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
}

function Wipe-DemoDirs {
  Assert-DemoDirIsOurs
  if (-not (Test-Path -LiteralPath $DemoDir)) { return }
  foreach ($n in 'data', 'media', 'server.log', 'server.err.log', 'server.pid', $MarkerName) {
    Remove-DemoPath (Join-Path $DemoDir $n)
  }
  if (@(Get-ChildItem -LiteralPath $DemoDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
    Remove-Item -LiteralPath $DemoDir -Force
  }
}

# ---------- server process handling ----------

$script:Server = $null

function Test-DemoServerPid($procId) {
  if (-not $procId) { return $false }
  $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
  return ($null -ne $p -and $p.ProcessName -like 'pocket-nas-server*')
}

function Stop-DemoPid($procId) {
  if (Test-DemoServerPid $procId) {
    Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20; $i++) {
      if (-not (Get-Process -Id $procId -ErrorAction SilentlyContinue)) { break }
      Start-Sleep -Milliseconds 250
    }
  }
}

function Stop-StaleServer {
  if (-not (Test-Path -LiteralPath $PidFile)) { return }
  $old = (Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
  if ($old -match '^\d+$' -and (Test-DemoServerPid ([int]$old))) {
    Warn "Stopping the demo server from an earlier run (pid $old)."
    Stop-DemoPid ([int]$old)
  }
  Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
}

function Test-PortInUse {
  $c = New-Object System.Net.Sockets.TcpClient
  try {
    $r = $c.BeginConnect('127.0.0.1', [int]$Port, $null, $null)
    if ($r.AsyncWaitHandle.WaitOne(500) -and $c.Connected) { return $true }
    return $false
  } catch { return $false } finally { $c.Close() }
}

# ---------- -Reset ----------

if ($Reset) {
  Step 'Resetting the demo'
  Assert-DemoDirIsOurs
  Stop-StaleServer
  if (Test-Path -LiteralPath $DemoDir) {
    Wipe-DemoDirs
    Ok "Removed the demo data and sample media in $DemoDir"
  } else {
    Ok "Nothing to reset ($DemoDir does not exist)"
  }
  Say '  Your real data\ folder and media were not touched.'
  exit 0
}

# ---------- prerequisites ----------

Step 'Checking prerequisites'
$missing = $false

$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
  $nodeVer = (& node -v).Trim()
  $nodeMajor = [int](($nodeVer.TrimStart('v')).Split('.')[0])
  if ($nodeMajor -ge 20) { Ok "Node.js $nodeVer" }
  else { Warn "Node.js $nodeVer is too old. Pocket NAS needs Node.js 20 or newer: https://nodejs.org"; $missing = $true }
} else {
  Warn 'Node.js is not installed. Install version 20 or newer: https://nodejs.org (or: winget install OpenJS.NodeJS.LTS)'
  $missing = $true
}
if (Get-Command npm -ErrorAction SilentlyContinue) { Ok 'npm found' } else { Warn 'npm is missing (it comes with Node.js).'; $missing = $true }
if (Get-Command cargo -ErrorAction SilentlyContinue) { Ok 'Rust found' }
else { Warn 'Rust is not installed. Get it from https://rustup.rs and restart PowerShell.'; $missing = $true }
if ($missing) { Fail 'Install the items marked [!] above, then run this again.' }

$ffmpegName = if ($env:POCKET_NAS_FFMPEG) { $env:POCKET_NAS_FFMPEG } else { 'ffmpeg' }
if (Get-Command $ffmpegName -ErrorAction SilentlyContinue) { Ok 'ffmpeg found (a sample video will be generated)' }
else { Warn 'ffmpeg not found: the sample video is skipped. Everything else works. (winget install Gyan.FFmpeg)' }

# ---------- stop leftovers, check the port ----------

Assert-DemoDirIsOurs
Stop-StaleServer
if (Test-PortInUse) {
  Fail "Port $Port is already in use by another program.`n       Stop it, or pick another port:  `$env:PORT='8788'; scripts\demo.ps1"
}

# ---------- build ----------

Set-Location $RepoRoot

Step 'Web UI'
function Test-WebStale {
  $dist = Join-Path $RepoRoot 'web\dist\index.html'
  if (-not (Test-Path -LiteralPath $dist)) { return $true }
  $stamp = (Get-Item -LiteralPath $dist).LastWriteTimeUtc
  $paths = @('web\src', 'web\index.html', 'web\package.json', 'web\package-lock.json', 'web\vite.config.ts', 'web\tsconfig.json') |
    ForEach-Object { Join-Path $RepoRoot $_ } | Where-Object { Test-Path -LiteralPath $_ }
  foreach ($p in $paths) {
    $newer = Get-ChildItem -LiteralPath $p -Recurse -File -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTimeUtc -gt $stamp } | Select-Object -First 1
    if ($newer) { return $true }
    if ((Test-Path -LiteralPath $p -PathType Leaf) -and (Get-Item -LiteralPath $p).LastWriteTimeUtc -gt $stamp) { return $true }
  }
  return $false
}
if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot 'web\node_modules'))) {
  Say '  Installing web dependencies (first run only)...'
  Push-Location (Join-Path $RepoRoot 'web')
  try { & npm ci --no-audit --no-fund --loglevel=error; if ($LASTEXITCODE -ne 0) { Fail 'npm install failed in web\.' } } finally { Pop-Location }
}
if (Test-WebStale) {
  Say '  Building the web UI...'
  Push-Location (Join-Path $RepoRoot 'web')
  try { & npm run build --silent; if ($LASTEXITCODE -ne 0) { Fail "The web UI build failed. Run 'cd web; npm run build' to see why." } } finally { Pop-Location }
  Ok 'Web UI built'
} else {
  Ok 'Web UI is up to date'
}

Step 'Server (release build)'
$targetRoot = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $RepoRoot 'server\target' }
$exeName = if ($IsWin) { 'pocket-nas-server.exe' } else { 'pocket-nas-server' }
$ServerBin = Join-Path (Join-Path $targetRoot 'release') $exeName
if (-not (Test-Path -LiteralPath $ServerBin)) {
  Say '  First build compiles everything and takes a few minutes. Later runs skip this.'
}
& cargo build --release --manifest-path (Join-Path $RepoRoot 'server\Cargo.toml') --quiet
if ($LASTEXITCODE -ne 0) { Fail "The server build failed. Run 'cd server; cargo build --release' to see why." }
if (-not (Test-Path -LiteralPath $ServerBin)) { Fail "Built the server but could not find $ServerBin." }
Ok 'Server is up to date'

# ---------- fresh demo folders and sample media ----------

Step "Creating throwaway demo folders in $DemoDir"
Wipe-DemoDirs
New-Item -ItemType Directory -Force -Path $DataDir, $MediaDir | Out-Null
Set-Content -LiteralPath $Marker -Value 'Pocket NAS demo folder. Safe to delete with: scripts\demo.ps1 -Reset'
$mediaOut = & node (Join-Path $RepoRoot 'scripts\demo-media.mjs') $MediaDir
if ($LASTEXITCODE -ne 0) { Fail 'Generating the sample media failed.' }
$mediaOut | ForEach-Object { Say "  $_" }

# ---------- start the server, seed, run until Ctrl+C ----------

# Start the server on the given address and wait until it listens.
function Start-DemoServer([string]$bindHost) {
  $saved = @{}
  foreach ($n in 'POCKET_NAS_PUBLIC_URL', 'POCKET_NAS_TRUST_PROXY', 'HEARTH_BIND', 'NAS_BIND', 'HEARTH_DATA_DIR', 'NAS_DATA_DIR', 'POCKET_NAS_DATA_DIR', 'POCKET_NAS_BIND') {
    $saved[$n] = [Environment]::GetEnvironmentVariable($n)
    [Environment]::SetEnvironmentVariable($n, $null)
  }
  $env:POCKET_NAS_DATA_DIR = $DataDir
  $env:POCKET_NAS_BIND = "${bindHost}:$Port"
  try {
    $script:Server = Start-Process -FilePath $ServerBin -ArgumentList '--no-tray' -WorkingDirectory $DemoDir -PassThru -NoNewWindow `
      -RedirectStandardOutput $LogFile -RedirectStandardError $ErrFile
  } finally {
    foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
  }
  Set-Content -LiteralPath $PidFile -Value $script:Server.Id
  for ($i = 0; $i -lt 60; $i++) {
    if ($script:Server.HasExited) {
      if (Test-Path $ErrFile) { Get-Content $ErrFile -Tail 20 | Write-Host }
      Fail "The server exited right away. Log: $ErrFile"
    }
    if (Test-PortInUse) { return }
    Start-Sleep -Milliseconds 250
  }
  Fail "The server did not start listening on port $Port. Log: $ErrFile"
}

try {
  # Seeding always happens on loopback only, so nobody else on the network can reach the
  # open setup screen. With -Lan the server is restarted on the Wi-Fi address afterwards.
  Step "Starting the server on 127.0.0.1:$Port"
  $BaseUrl = "http://127.0.0.1:$Port"
  Start-DemoServer '127.0.0.1'

  if ($Lan) {
    $bytes = New-Object byte[] 9
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    $DemoPassword = 'demo-' + (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
  }

  Step 'Setting up the demo account, shares and sample data'
  $seedOut = & node (Join-Path $RepoRoot 'scripts\demo-seed.mjs') $BaseUrl $MediaDir $DemoUser $DemoPassword 2>&1
  if ($LASTEXITCODE -ne 0) {
    $seedOut | ForEach-Object { Write-Host $_ }
    if (Test-Path $ErrFile) { Get-Content $ErrFile -Tail 20 | Write-Host }
    Fail "Seeding the demo failed. Server logs: $LogFile and $ErrFile"
  }
  $seedLines = @($seedOut | ForEach-Object { "$_" })
  $seedLines | Where-Object { $_ -like '  - *' } | ForEach-Object { Say $_ }
  $LinkDownload = (($seedLines | Where-Object { $_ -like 'LINK_DOWNLOAD=*' } | Select-Object -First 1) -replace '^LINK_DOWNLOAD=', '')

  if ($Lan) {
    Step "Restarting the server on 0.0.0.0:$Port (your Wi-Fi)"
    Stop-DemoPid $script:Server.Id
    Start-DemoServer '0.0.0.0'
  }

  # LAN address
  $LanIp = ''
  try {
    foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -in 'Loopback', 'Tunnel') { continue }
      $props = $nic.GetIPProperties()
      if (-not ($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' })) { continue }
      $addr = $props.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
      if ($addr) { $LanIp = $addr.Address.ToString(); break }
    }
  } catch { $LanIp = '' }

  $hasVideo = (Test-Path (Join-Path $MediaDir '.video')) -and ((Get-Content (Join-Path $MediaDir '.video') -Raw).Trim() -eq '1')
  Say ''
  Write-Host 'Pocket NAS demo is ready' -ForegroundColor Green
  Say "  Open        $BaseUrl"
  $pwNote = if ($Lan) { '(random for this run, throwaway)' } else { '(throwaway, local only)' }
  Say "  Sign in     username $DemoUser   password $DemoPassword   $pwNote"
  if ($Lan) {
    if ($LanIp) { Write-Host "  Phone / Mac http://${LanIp}:$Port   on your Wi-Fi: anyone there who has the password can sign in" -ForegroundColor Yellow }
    else { Say '  Phone / Mac listening on your Wi-Fi, but no LAN address was found. Check the Connect page.' }
  } else {
    if ($LanIp) { Say "  Phone / Mac http://${LanIp}:$Port  (only works if you restart with -Lan)" }
    else { Say '  Phone / Mac restart with -Lan to let a phone on your Wi-Fi connect' }
  }
  Say '  (Windows may ask to allow the server through the firewall. Choose Private networks.)'
  Say ''
  Say 'Cheat sheet'
  Say "  Home        free space, shares, 'Search vault'"
  Say '  Files       Photos / Documents / Media. Upload by drag and drop. Right-click or select for actions'
  if ($hasVideo) { Say '  Video       Media > Videos > Test pattern (generated).mp4, drag the seek bar' }
  else { Say '  Video       no ffmpeg, so no sample video. Upload your own MP4 or WebM to show seeking' }
  Say '  Search      try:  budget  |  tram  |  quarterly   (matches names and text inside files)'
  Say '  Tidy up     Duplicates, Large files (100 MB+), Old files, Junk. Everything goes to Trash'
  Say '  Favorites   5 starred items.  Tags: Lisbon 2026, Receipts, To review'
  Say '  Trash       1 file waiting: Documents > Old drafts > obsolete-notes.txt'
  Say "  Share link  $LinkDownload"
  Say '  Albums and playlists: 2 albums and 1 playlist, visible in the phone / Mac app'
  Say '  Assistant   needs your own API key. Skip it live unless you configured one'
  Say ''
  Say "  Server log  $LogFile"
  Say '  Press Ctrl+C to stop the server.  Wipe the demo files afterwards:  scripts\demo.ps1 -Reset'
  Say ''

  if ($Open) { Start-Process $BaseUrl }

  while (-not $script:Server.HasExited) { Start-Sleep -Milliseconds 300 }
  if (Test-Path $ErrFile) { Get-Content $ErrFile -Tail 20 | Write-Host }
  $script:Server = $null
  Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
  Fail "The server stopped unexpectedly. Log: $LogFile"
} finally {
  if ($script:Server) {
    if (-not $script:Server.HasExited) { Stop-DemoPid $script:Server.Id }
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    Say ''
    Say 'Demo server stopped. Nothing is running. To wipe the demo files: scripts\demo.ps1 -Reset'
  }
}
