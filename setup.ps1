<#
.SYNOPSIS
Installs the Windows portion of this dotfiles repository.

.DESCRIPTION
Installs optional command-line tools with winget or Chocolatey, backs up an
existing PowerShell profile, links this repository's profile, and includes the
shared non-secret Git configuration. Git Credential Manager uses the DPAPI
store so HTTPS Git works in an OpenSSH session. GitHub CLI authentication is
opt-in because the browser/device approval must be completed by the account
owner, and it is not installed as Git's credential helper.

.EXAMPLE
Set-ExecutionPolicy -Scope Process Bypass -Force
.\setup.ps1 -GitHub
#>
[CmdletBinding()]
param(
    [switch]$SkipPackages,
    [switch]$GitHub,
    [switch]$CreateSshKey,
    [switch]$DryRun,
    [switch]$SystemUpgrade
)

$ErrorActionPreference = 'Stop'
$RepoDir = Split-Path -Parent $PSCommandPath
$Done = [System.Collections.Generic.List[string]]::new()
$Skipped = [System.Collections.Generic.List[string]]::new()
$Pending = [System.Collections.Generic.List[string]]::new()

function Add-SetupStatus {
    param(
        [ValidateSet('Done', 'Skipped', 'Pending')][string]$Category,
        [string]$Message
    )
    switch ($Category) {
        'Done' { $Done.Add($Message) }
        'Skipped' { $Skipped.Add($Message) }
        'Pending' { $Pending.Add($Message) }
    }
}

function Show-SetupSummary {
    Write-Host "`nSetup summary"
    Write-Host 'Done:'
    if ($Done.Count) { $Done | ForEach-Object { Write-Host "  - $_" } } else { Write-Host '  - Nothing was changed.' }
    Write-Host 'Skipped:'
    if ($Skipped.Count) { $Skipped | ForEach-Object { Write-Host "  - $_" } } else { Write-Host '  - Nothing.' }
    Write-Host 'Still to do:'
    if ($Pending.Count) { $Pending | ForEach-Object { Write-Host "  - $_" } } else { Write-Host '  - Nothing.' }
}

function Invoke-SetupCommand {
    param([scriptblock]$Command, [string]$Description)

    if ($DryRun) {
        Write-Host "[dry-run] $Description"
        return
    }
    & $Command
}

function Install-Tools {
    $wingetPackages = @(
        'Git.Git', 'GitHub.cli', 'junegunn.fzf', 'BurntSushi.ripgrep.MSVC',
        'sharkdp.fd', 'sharkdp.bat', 'eza-community.eza', 'ajeetdsouza.zoxide',
        'zyedidia.micro', 'dandavison.delta', 'direnv.direnv', 'astral-sh.uv'
    )

    # Each tool is optional. Continue after a single catalog or install failure
    # so a newly provisioned machine still gets the rest of the configuration.
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        foreach ($package in $wingetPackages) {
            try {
                Invoke-SetupCommand { winget install --id $package --exact --accept-package-agreements --accept-source-agreements } "Install $package"
                if (-not $DryRun -and $LASTEXITCODE -ne 0) { throw "winget returned exit code $LASTEXITCODE" }
                if ($DryRun) { Add-SetupStatus Pending "Would install: $package" } else { Add-SetupStatus Done "Installed or already present: $package" }
            }
            catch {
                Write-Warning "Skipped ${package}: $($_.Exception.Message)"
            }
        }
    }
    elseif (Get-Command choco -ErrorAction SilentlyContinue) {
        $chocoPackages = @('git', 'gh', 'fzf', 'ripgrep', 'fd', 'bat', 'eza', 'zoxide', 'micro', 'delta', 'direnv', 'uv')
        foreach ($package in $chocoPackages) {
            try {
                Invoke-SetupCommand { choco install $package --yes } "Install $package"
                if (-not $DryRun -and $LASTEXITCODE -ne 0) { throw "Chocolatey returned exit code $LASTEXITCODE" }
                if ($DryRun) { Add-SetupStatus Pending "Would install: $package" } else { Add-SetupStatus Done "Installed or already present: $package" }
            }
            catch {
                Write-Warning "Skipped ${package}: $($_.Exception.Message)"
            }
        }
    }
    else {
        Write-Warning 'Neither winget nor Chocolatey is available. Install the tools listed in README.md manually.'
        Add-SetupStatus Skipped 'Package installation: no supported package manager'
    }
}

function Get-Python313 {
    $versionCheck = 'import sys; raise SystemExit(sys.version_info[:2] != (3, 13))'
    foreach ($name in @('python3.13', 'python3', 'python')) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($command) {
            & $command.Source -c $versionCheck
            if ($LASTEXITCODE -eq 0) {
                return [pscustomobject]@{ Path = $command.Source; Arguments = @() }
            }
        }
    }

    $launcher = Get-Command py -ErrorAction SilentlyContinue
    if ($launcher) {
        & $launcher.Source -3.13 -c $versionCheck
        if ($LASTEXITCODE -eq 0) {
            return [pscustomobject]@{ Path = $launcher.Source; Arguments = @('-3.13') }
        }
    }

    $uv = Get-Command uv -ErrorAction SilentlyContinue
    if ($uv) {
        $pythonPath = (& $uv.Source python find 3.13 2>$null)
        if ($pythonPath -and (Test-Path -LiteralPath $pythonPath)) {
            & $pythonPath -c $versionCheck
            if ($LASTEXITCODE -eq 0) {
                return [pscustomobject]@{ Path = $pythonPath; Arguments = @() }
            }
        }
    }
}

function Setup-Python {
    # Reuse global tooling first. Only bootstrap uv and Python when 3.13 is
    # absent, then install pip and pipx individually if their commands are also
    # missing. This avoids a duplicate environment-local Python toolchain.
    $python = Get-Python313
    if ($python) {
        Add-SetupStatus Skipped "Python 3.13 already available: $($python.Path)"
    }
    else {
        $uv = Get-Command uv -ErrorAction SilentlyContinue
        if (-not $uv) {
            if ($DryRun) {
                Add-SetupStatus Pending 'Would install default Python 3.13 with uv'
                $python = [pscustomobject]@{ Path = 'python3.13'; Arguments = @() }
            }
            else {
                Add-SetupStatus Pending 'Install uv, restart PowerShell, then rerun setup'
                return
            }
        }
        else {
            if ($DryRun) {
                Add-SetupStatus Pending 'Would install default Python 3.13 with uv'
                $python = [pscustomobject]@{ Path = 'python3.13'; Arguments = @() }
            }
            else {
                & $uv.Source python install --default 3.13
                if ($LASTEXITCODE -ne 0) { Add-SetupStatus Skipped 'Could not install Python 3.13'; return }
                $python = Get-Python313
                Add-SetupStatus Done "Installed Python 3.13: $($python.Path)"
            }
        }
    }

    if ((Get-Command pip -ErrorAction SilentlyContinue) -or
        (Get-Command pip3 -ErrorAction SilentlyContinue)) {
        Add-SetupStatus Skipped 'pip is already available'
    }
    elseif ($DryRun) {
        Add-SetupStatus Pending 'Would install pip for Python 3.13'
    }
    else {
        & $python.Path @($python.Arguments + @('-m', 'ensurepip', '--upgrade'))
        if ($LASTEXITCODE -ne 0) { Add-SetupStatus Skipped 'Could not install pip for Python 3.13' }
        else { Add-SetupStatus Done 'Installed pip for Python 3.13' }
    }

    if (Get-Command pipx -ErrorAction SilentlyContinue) {
        Add-SetupStatus Skipped 'pipx is already available'
    }
    elseif (Get-Command uv -ErrorAction SilentlyContinue) {
        # A uv-managed Python rejects pip install --user. uv tool installs pipx
        # in its own environment and links the command into the user bin directory.
        if ($DryRun) {
            Add-SetupStatus Pending 'Would install pipx with uv'
        }
        else {
            uv tool install pipx
            if ($LASTEXITCODE -ne 0) { Add-SetupStatus Skipped 'Could not install pipx' }
            else { Add-SetupStatus Done 'Installed pipx with uv' }
        }
    }
    elseif ($DryRun) {
        Add-SetupStatus Pending 'Would install pipx and configure its application path'
    }
    else {
        & $python.Path @($python.Arguments + @('-m', 'pip', 'install', '--user', 'pipx'))
        if ($LASTEXITCODE -ne 0) { Add-SetupStatus Skipped 'Could not install pipx'; return }
        & $python.Path @($python.Arguments + @('-m', 'pipx', 'ensurepath'))
        if ($LASTEXITCODE -ne 0) { Add-SetupStatus Skipped 'Could not configure the pipx application path' }
        else { Add-SetupStatus Done 'Installed pipx and configured its application path' }
    }
}

function Install-Profile {
    # The linked profile aliases cd to z when zoxide is installed.
    # Set-Location remains the exact path change.
    $profileDirectory = Split-Path -Parent $PROFILE
    $backupDirectory = Join-Path $HOME ".dotfiles-backup\$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $sourceProfile = Join-Path $RepoDir 'powershell\Microsoft.PowerShell_profile.ps1'

    if ((Test-Path -LiteralPath $PROFILE) -and -not ((Get-Item -LiteralPath $PROFILE).LinkType -eq 'SymbolicLink')) {
        Invoke-SetupCommand { New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null } "Create backup directory"
        Invoke-SetupCommand { Move-Item -LiteralPath $PROFILE -Destination $backupDirectory } "Back up existing PowerShell profile"
        Write-Host "Backed up $PROFILE to $backupDirectory"
    }
    Invoke-SetupCommand { New-Item -ItemType Directory -Path $profileDirectory -Force | Out-Null } "Create PowerShell profile directory"
    if (Test-Path -LiteralPath $PROFILE) {
        Invoke-SetupCommand { Remove-Item -LiteralPath $PROFILE -Force } "Replace existing profile link"
    }
    try {
        Invoke-SetupCommand { New-Item -ItemType SymbolicLink -Path $PROFILE -Target $sourceProfile | Out-Null } "Link PowerShell profile"
        Write-Host "Linked $PROFILE"
        if ($DryRun) {
            Add-SetupStatus Pending "Would link: $PROFILE"
            Add-SetupStatus Pending 'PowerShell cd aliases to z when zoxide is installed'
        }
        else {
            Add-SetupStatus Done "Linked: $PROFILE"
            Add-SetupStatus Done 'PowerShell cd aliases to z when zoxide is installed'
        }
    }
    catch {
        # Some Windows installations disallow symlinks without Developer Mode
        # or elevation. A tiny loader preserves live updates from this repo.
        $loader = ". '$($sourceProfile.Replace("'", "''"))'"
        Invoke-SetupCommand { Set-Content -LiteralPath $PROFILE -Value $loader -Encoding utf8 } "Create PowerShell profile loader"
        Write-Warning "Could not create a symbolic link; created a profile loader instead."
        Add-SetupStatus Done "Created profile loader: $PROFILE"
        Add-SetupStatus Done 'PowerShell cd aliases to z when zoxide is installed'
    }
}

function Remove-GitHubCliCredentialHelper {
    # `gh auth setup-git` inserts a host helper that reads Windows Credential
    # Manager. An OpenSSH session cannot use that vault, so Git falls back to
    # asking for a username. Remove those helpers and let the system Git
    # Credential Manager helper, with the DPAPI store, handle GitHub again.
    foreach ($hostName in @('github.com', 'gist.github.com')) {
        $key = "credential.https://$hostName.helper"
        $helpers = @(git config --global --get-all $key 2>$null)
        if ($LASTEXITCODE -ne 0) { continue }
        $usesGh = $false
        foreach ($helper in $helpers) {
            if ($helper -match 'auth git-credential') { $usesGh = $true }
        }
        if (-not $usesGh) { continue }
        git config --global --unset-all $key
        if ($LASTEXITCODE -ne 0) { throw "Could not remove the GitHub CLI credential helper for $hostName." }
        Add-SetupStatus Done "Removed GitHub CLI credential helper for $hostName"
    }
}

function Add-GitHubCredentialStatus {
    # Accounts already stored in Windows Credential Manager are invisible after
    # the store switches to DPAPI. An empty list means Git HTTPS still needs
    # one interactive login to fill the new store.
    $output = @(git credential-manager github list 2>&1)
    $exitCode = $LASTEXITCODE
    $lines = @($output | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    $signedIn = $exitCode -eq 0 -and $lines -and -not (($lines -join "`n") -match '(?i)no accounts')
    if ($signedIn) {
        Add-SetupStatus Done 'Git Credential Manager has a GitHub account'
    }
    else {
        Add-SetupStatus Pending 'Sign in Git for HTTPS: git credential-manager github login'
    }
}

function Configure-Git {
    Invoke-SetupCommand { git config --global include.path (Join-Path $RepoDir '.gitconfig') } 'Include shared Git configuration'
    # wincredman cannot persist credentials in a Windows OpenSSH session.
    # DPAPI encrypts the token for this user profile, which SSH and the desktop both load.
    Invoke-SetupCommand { git config --global credential.credentialStore dpapi } 'Store Git credentials with DPAPI'
    if ($DryRun) {
        Add-SetupStatus Pending 'Would include shared Git configuration'
        Add-SetupStatus Pending 'Would set credential.credentialStore to dpapi'
        Add-SetupStatus Pending 'Git identity not checked during dry run'
        return
    }
    Add-SetupStatus Done 'Included shared Git configuration'
    Add-SetupStatus Done 'Git Credential Manager uses the DPAPI store'
    Remove-GitHubCliCredentialHelper
    Add-GitHubCredentialStatus
    if (-not (git config --global --get user.name)) {
        $name = Read-Host 'Git display name (leave blank to configure later)'
        if ($name) { git config --global user.name $name }
    }
    if (-not (git config --global --get user.email)) {
        $email = Read-Host 'Git email (leave blank to configure later)'
        if ($email) { git config --global user.email $email }
    }
    if (git config --global --get user.name) { Add-SetupStatus Done 'Git display name is configured' }
    else { Add-SetupStatus Pending 'Set Git display name: git config --global user.name "Your Name"' }
    if (git config --global --get user.email) { Add-SetupStatus Done 'Git email is configured' }
    else { Add-SetupStatus Pending 'Set Git email: git config --global user.email "you@example.com"' }
}

function Connect-GitHub {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Warning 'GitHub CLI is not installed. Rerun after installing gh.'
        Add-SetupStatus Pending 'Install GitHub CLI, then rerun with -GitHub'
        return
    }
    if ($DryRun) {
        Add-SetupStatus Pending 'Would authenticate GitHub CLI'
        if ($CreateSshKey) { Add-SetupStatus Pending 'Would create/upload an SSH key' }
        return
    }
    gh auth status | Out-Null
    if ($LASTEXITCODE -ne 0) {
        # Over SSH, a browser would open on the device being configured.
        # A closed stdin makes GitHub CLI print a one-time code and URL and
        # wait; finish that login in a browser on another computer.
        $sshSession = $env:SSH_CONNECTION -or $env:SSH_CLIENT -or $env:SSH_TTY
        if ($sshSession) {
            Write-Host 'Copy the one-time code, open the URL on a computer that has a browser, and approve GitHub CLI.'
            Invoke-SetupCommand { $null | gh auth login --hostname github.com --git-protocol https --web } 'Sign in to GitHub with a one-time code'
        }
        else {
            Invoke-SetupCommand { gh auth login --git-protocol https --web } 'Open GitHub authentication'
        }
        if (-not $DryRun -and $LASTEXITCODE -ne 0) {
            throw 'GitHub authentication did not complete.'
        }
    }
    # Do not run `gh auth setup-git`. It would replace Git Credential Manager
    # for github.com, and GitHub CLI stores its token in Windows Credential
    # Manager, which cannot persist credentials over SSH.
    if ($CreateSshKey) {
        $key = Join-Path $HOME '.ssh\id_ed25519'
        if (-not (Test-Path $key)) {
            Invoke-SetupCommand { ssh-keygen -t ed25519 -f $key -C (git config --global --get user.email) } 'Create SSH key'
            if ($LASTEXITCODE -ne 0) { throw 'Creating the SSH key failed.' }
        }
        Invoke-SetupCommand { gh ssh-key add "$key.pub" --title "$env:COMPUTERNAME-$(Get-Date -Format 'yyyy-MM-dd')" } 'Upload SSH key to GitHub'
        if ($LASTEXITCODE -ne 0) { throw 'Uploading the SSH key to GitHub failed.' }
        Add-SetupStatus Done 'Uploaded SSH public key to GitHub'
    }
    gh auth status
    if ($LASTEXITCODE -ne 0) { throw 'GitHub authentication status could not be verified.' }
    Add-SetupStatus Done 'Authenticated GitHub CLI'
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
}

function Get-GrokMajorVersion {
    param([string]$GrokPath)
    $versionText = & $GrokPath --version 2>$null
    if ($versionText -match '(\d+)\.') { return [int]$Matches[1] }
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

function Test-SshSession {
    return [bool]($env:SSH_CONNECTION -or $env:SSH_CLIENT -or $env:SSH_TTY)
}

# Check the Grok CLI and, when it can serve Remote Control, register a logon
# task that keeps one minimized interactive session running. Setup does not
# install Grok itself: the CLI is optional, and a missing install is reported
# so the rest of the machine configuration can still finish.
function Configure-GrokRemote {
    $grokPath = Get-GrokCliPath
    $helper = Join-Path $RepoDir 'scripts\grok-remote.ps1'
    $taskName = 'GrokRemoteControl'

    if (-not $grokPath) {
        Add-SetupStatus Pending 'Install Grok Build CLI: irm https://x.ai/cli/unified/install.ps1 | iex'
        return
    }

    $versionText = (& $grokPath --version 2>$null)
    $majorVersion = Get-GrokMajorVersion $grokPath
    if (-not $majorVersion -or $majorVersion -lt 2) {
        Add-SetupStatus Pending "Update Grok Build CLI to 2.0 or later for Remote Control (found: $versionText)"
        return
    }
    Add-SetupStatus Done "Grok Build CLI is available: $versionText"

    $signedIn = Test-GrokSignedIn $grokPath
    if ($signedIn) {
        Add-SetupStatus Done 'Grok Build CLI is signed in'
    }
    elseif (Test-SshSession) {
        Add-SetupStatus Pending 'Sign in the Grok CLI: grok login --device-auth'
    }
    else {
        Add-SetupStatus Pending 'Sign in the Grok CLI: grok login'
    }

    if (-not (Test-Path -LiteralPath $helper)) {
        Add-SetupStatus Pending "Missing Grok Remote Control helper: $helper"
        return
    }

    if ($DryRun) {
        Add-SetupStatus Pending "Would register Grok Remote Control logon task: $taskName"
        return
    }

    $powershell = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $powershell)) {
        $powershell = 'powershell.exe'
    }
    $action = New-ScheduledTaskAction -Execute $powershell -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$helper`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName
    Add-SetupStatus Done "Grok Remote Control logon task is registered: $taskName"

    if ($signedIn) {
        Add-SetupStatus Pending 'Enable Remote Control once: open the minimized Grok window, run /remote, then approve the phone'
    }
    else {
        Add-SetupStatus Pending 'After grok login, open the minimized Grok window and run /remote'
    }
}

if ($SystemUpgrade) {
    Write-Warning '-SystemUpgrade applies only to apt-based Linux; no Windows system upgrade was run.'
    Add-SetupStatus Skipped 'System upgrade: only available on apt-based Linux'
}
if (-not $SkipPackages) { Install-Tools }
else { Add-SetupStatus Skipped 'Package installation requested to be skipped' }
Setup-Python
Install-Profile
Configure-Git
if ($GitHub -or $CreateSshKey) { Connect-GitHub }
else { Add-SetupStatus Pending 'Sign in GitHub CLI for gh commands: rerun with -SkipPackages -GitHub or -CreateSshKey' }
Configure-GrokRemote
Show-SetupSummary
Write-Host "`nRestart PowerShell to load the profile."
