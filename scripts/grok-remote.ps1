# Keep one Grok CLI window running so Remote Control stays reachable while
# this user is logged in and the computer is awake.
#
# Remote Control needs a live interactive Grok UI. A grok -p run does not count.
# This helper never starts that UI until grok 2.0+ is installed and the CLI is
# signed in. Windows has no tmux persist path, so the UI runs minimized.

$ErrorActionPreference = 'Stop'
$RetrySeconds = 10
if ($env:GROK_REMOTE_RETRY_SECONDS) {
    $RetrySeconds = [int]$env:GROK_REMOTE_RETRY_SECONDS
}
$WorkDir = if ($env:GROK_REMOTE_CWD) { $env:GROK_REMOTE_CWD } else { $HOME }
$PidFile = Join-Path $HOME '.grok-remote.pid'

function Write-GrokRemoteLog {
    param([string]$Message)
    Write-Host "grok-remote: $Message"
}

function Get-GrokCliPath {
    $command = Get-Command grok -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }

    foreach ($candidate in @(
        (Join-Path $HOME '.local\bin\grok.exe'),
        (Join-Path $HOME '.grok\bin\grok.exe')
    )) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

function Get-GrokMajorVersion {
    param([string]$GrokPath)
    $versionText = & $GrokPath --version 2>$null
    if ($versionText -match '(\d+)\.') { return [int]$Matches[1] }
    return $null
}

function Test-GrokSignedIn {
    param([string]$GrokPath)
    try {
        $status = & $GrokPath whoami --format json 2>$null | ConvertFrom-Json
        return [bool]$status.isAuthenticated
    }
    catch {
        return $false
    }
}

function Get-GrokRemoteProcess {
    if (-not (Test-Path -LiteralPath $PidFile)) { return $null }
    $storedPid = (Get-Content -LiteralPath $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $storedPid) { return $null }
    return Get-Process -Id $storedPid -ErrorAction SilentlyContinue
}

$grokPath = Get-GrokCliPath
if (-not $grokPath) {
    Write-GrokRemoteLog 'grok is not installed; not starting a Remote Control session'
    exit 0
}

$majorVersion = Get-GrokMajorVersion $grokPath
if (-not $majorVersion -or $majorVersion -lt 2) {
    Write-GrokRemoteLog 'grok 2.0 or later is required for Remote Control'
    exit 0
}

# Stay alive after logon so a later grok login, or a closed Grok window, can
# recover without waiting for the next reboot. Missing or outdated grok exits
# above: those need setup to run again, not a tight restart loop.
while ($true) {
    if (-not (Test-GrokSignedIn $grokPath)) {
        Write-GrokRemoteLog 'CLI is not signed in; waiting for grok login'
        Start-Sleep -Seconds $RetrySeconds
        continue
    }

    $running = Get-GrokRemoteProcess
    if ($running) {
        Start-Sleep -Seconds $RetrySeconds
        continue
    }

    Write-GrokRemoteLog "starting minimized Grok session in $WorkDir"
    $process = Start-Process -FilePath $grokPath -ArgumentList @('--fullscreen', '--cwd', $WorkDir) -WorkingDirectory $WorkDir -WindowStyle Minimized -PassThru
    Set-Content -LiteralPath $PidFile -Value $process.Id -Encoding ascii
    Write-GrokRemoteLog "session pid $($process.Id) is running"
    Start-Sleep -Seconds $RetrySeconds
}
