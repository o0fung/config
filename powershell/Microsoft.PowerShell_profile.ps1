# Cross-platform productivity profile for native Windows PowerShell.
# It deliberately uses built-in commands until optional replacements exist.

# Native tools such as direnv read HOME. Windows PowerShell leaves it unset
# and only exposes the automatic $HOME variable.
if (-not $env:HOME) { $env:HOME = $HOME }

$env:Path = "$HOME\.local\bin;$env:Path"
$pythonEnvScripts = Join-Path $HOME '.venv\python-3.13\Scripts'
if (Test-Path $pythonEnvScripts) {
    # Prefer the shared, seeded Python 3.13 environment when setup created it.
    # Windows' app-managed Python remains unchanged and available by full path.
    $env:Path = "$pythonEnvScripts;$env:Path"
}

# WinGet writes new tool folders to the user Path in the registry.
# A terminal inherited from an already-running Cursor keeps the old Path,
# so optional commands such as ll never get defined.
$registryEntries = @(
    [Environment]::GetEnvironmentVariable('Path', 'User'),
    [Environment]::GetEnvironmentVariable('Path', 'Machine')
) -join ';' -split ';' | Where-Object { $_ }
$currentEntries = @($env:Path -split ';' | Where-Object { $_ })
foreach ($entry in $registryEntries) {
    if ($currentEntries -notcontains $entry) {
        $env:Path = "$env:Path;$entry"
        $currentEntries += $entry
    }
}

function prompt {
    $success = $?
    $color = if ($success) { 'Green' } else { 'Red' }
    Write-Host "$env:USERNAME@$env:COMPUTERNAME " -ForegroundColor Green -NoNewline
    Write-Host "$(Get-Location) " -ForegroundColor Yellow -NoNewline
    Write-Host ($(if ($success) { '>' } else { '!' }) + ' ') -ForegroundColor $color -NoNewline
    return ' '
}

if (Get-Command zoxide -ErrorAction SilentlyContinue) {
    # zoxide prints the hook as one string per line. Invoke-Expression needs one script.
    Invoke-Expression ((& zoxide init powershell) -join "`n")
    # Match Zsh: cd is zoxide's jump. Set-Location stays the exact path change.
    # zoxide calls Set-Location internally, so this alias does not recurse.
    Set-Alias -Name cd -Value z -Force -Option AllScope
}

# One and two levels up. `..` is also the range operator (1..3), but a function
# of that name is still a normal command. zoxide gets a real path when it is
# installed, which is an exact change; otherwise use Set-Location.
function .. {
    if (Get-Command z -ErrorAction SilentlyContinue) { z .. }
    else { Set-Location .. }
}
function ... {
    if (Get-Command z -ErrorAction SilentlyContinue) { z ../.. }
    else { Set-Location ../.. }
}

# Newest real subdirectory of the current directory, by LastWriteTime.
# LastWriteTime updates when a child is added, removed, or renamed, not when a
# file inside the directory is edited. Hidden names and reparse points
# (junctions and symlinks) are skipped so this matches Zsh.
function cdd {
    $target = Get-ChildItem -Directory -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if (-not $target) {
        Write-Error 'cdd: no subdirectories'
        return
    }
    Set-Location -LiteralPath $target.FullName
}

if ((Get-Command direnv -ErrorAction SilentlyContinue) -and $PSVersionTable.PSVersion -ge [version]'7.2') {
    # direnv's PowerShell hook refuses Windows PowerShell 5.1.
    Invoke-Expression ((& direnv hook pwsh) -join "`n")
}

if (Get-Command eza -ErrorAction SilentlyContinue) {
    # eza prints nothing when it is given no path, even from the current directory.
    # A bare ll, la, or tree therefore lists "." explicitly.
    function ll {
        if ($args.Count -eq 0) { eza -l --git --git-repos --header --color-scale=all . }
        else { eza -l --git --git-repos --header --color-scale=all @args }
    }
    function la {
        if ($args.Count -eq 0) { eza -la --git --git-repos --header --color-scale=all . }
        else { eza -la --git --git-repos --header --color-scale=all @args }
    }
    function tree {
        if ($args.Count -eq 0) { eza --tree . }
        else { eza --tree @args }
    }
}
if (Get-Command bat -ErrorAction SilentlyContinue) { Set-Alias -Name cat -Value bat -Force -Option AllScope }
if (Get-Command micro -ErrorAction SilentlyContinue) { Set-Alias -Name nano -Value micro }
if (Get-Command python -ErrorAction SilentlyContinue) { Set-Alias -Name py -Value python }

function venv {
    param([string]$Name)
    $venvHome = if ($env:VENV_HOME) { $env:VENV_HOME } else { Join-Path $HOME 'venv' }

    # Current directory first, then the home store. One level only, including
    # hidden names such as .venv. A directory counts when its activate script
    # exists. When the shell is already in the home store, list those
    # directories only as home so they are not shown twice.
    $entries = @()
    $cwd = (Resolve-Path -LiteralPath $PWD).Path
    $homeRoot = $null
    if (Test-Path -LiteralPath $venvHome) {
        $homeRoot = (Resolve-Path -LiteralPath $venvHome).Path
    }

    if (-not $homeRoot -or ($cwd -ne $homeRoot)) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $cwd -Force -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $activate = Join-Path $dir.FullName 'Scripts\Activate.ps1'
            if (Test-Path -LiteralPath $activate) {
                $entries += [pscustomobject]@{ Name = $dir.Name; Place = 'this directory'; Activate = $activate }
            }
        }
    }
    if ($homeRoot) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $homeRoot -Force -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $activate = Join-Path $dir.FullName 'Scripts\Activate.ps1'
            if (Test-Path -LiteralPath $activate) {
                $entries += [pscustomobject]@{ Name = $dir.Name; Place = 'home'; Activate = $activate }
            }
        }
    }

    if (-not $Name) {
        $here = @($entries | Where-Object { $_.Place -eq 'this directory' })
        $home = @($entries | Where-Object { $_.Place -eq 'home' })
        if ($here.Count -eq 0 -and $home.Count -eq 0) {
            Write-Host "(no virtual environments in this directory or in $venvHome)"
            return
        }
        if ($here.Count -gt 0) {
            Write-Host 'this directory'
            foreach ($entry in $here) { Write-Host "  $($entry.Name)" }
        }
        if ($home.Count -gt 0) {
            Write-Host "home ($venvHome)"
            foreach ($entry in $home) { Write-Host "  $($entry.Name)" }
        }
        return
    }

    # A slash, a backslash, a leading tilde, or "." / ".." is a directory.
    # ".venv" has none of those, so it stays a name looked up in this
    # directory and then in $VENV_HOME.
    $activate = $null
    if ($Name -match '[\\/]' -or $Name -eq '.' -or $Name -eq '..' -or $Name.StartsWith('~')) {
        $root = $Name
        # Expand a leading ~ before resolving. "." / ".." and a trailing
        # slash are collapsed so deactivate cannot change which directory
        # is sourced. Windows venvs use Scripts; macOS and Linux use bin.
        if ($root -eq '~') {
            $root = $HOME
        } elseif ($root.StartsWith('~/') -or $root.StartsWith('~\')) {
            $root = Join-Path $HOME $root.Substring(2)
        }
        if (Test-Path -LiteralPath $root -PathType Container) {
            $root = (Resolve-Path -LiteralPath $root).ProviderPath
            foreach ($candidate in @(
                (Join-Path $root 'Scripts\Activate.ps1'),
                (Join-Path $root 'bin\Activate.ps1')
            )) {
                if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                    $activate = $candidate
                    break
                }
            }
        }
        if (-not $activate) {
            Write-Error "venv: not a virtual environment: $Name"
            return
        }
    } else {
        # First match wins. Entries were added for this directory before the home store.
        $match = $entries | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
        if (-not $match -or -not (Test-Path -LiteralPath $match.Activate)) {
            Write-Error "venv: not found in this directory or in ${venvHome}: $Name"
            return
        }
        $activate = $match.Activate
    }
    if (Get-Command deactivate -ErrorAction SilentlyContinue) { deactivate }
    . $activate
}

function ftxt {
    param([string]$Query = '')
    foreach ($tool in @('fzf', 'rg', 'bat', 'cursor')) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            Write-Error "ftxt requires $tool."
            return
        }
    }

    # Stream ripgrep results through fzf, then separate the selected path and
    # line number before handing Cursor its required path:line syntax.
    $selection = rg --line-number --no-heading --hidden --glob '!.git/*' --smart-case -- $Query |
        fzf --ansi --delimiter ':' --with-nth 3.. --preview 'bat --color=always --style=numbers --highlight-line {2} {1}'
    if ($selection -match '^(.*?):(\d+):') {
        cursor --goto "$($Matches[1]):$($Matches[2])"
    }
}
# Windows PowerShell defines ft as a read-only AllScope Format-Table alias.
# AllScope must be kept; -Force alone cannot replace that alias.
Set-Alias -Name ft -Value ftxt -Force -Option AllScope

function ffile {
    param([string]$Query = '')
    if (-not (Get-Command fzf -ErrorAction SilentlyContinue) -or -not (Get-Command fd -ErrorAction SilentlyContinue)) {
        Write-Error 'ffile requires fzf and fd.'
        return
    }

    $selection = fd --type file --type directory --exclude .git --exclude node_modules --exclude dist --exclude build |
        fzf --prompt 'files> ' --query $Query
    if (-not $selection) { return }

    $item = Get-Item -LiteralPath $selection
    if ($item.PSIsContainer) {
        Set-Location -LiteralPath $item.FullName
        if (Get-Command zoxide -ErrorAction SilentlyContinue) { zoxide add -- $item.FullName }
    }
    else {
        if (Get-Command zoxide -ErrorAction SilentlyContinue) { zoxide add -- $item.DirectoryName }
        Invoke-Item -LiteralPath $item.FullName
    }
}
Set-Alias -Name ff -Value ffile

# Machine-specific commands and environment values belong here, outside Git.
$localProfile = Join-Path $PSScriptRoot 'local.ps1'
if (Test-Path $localProfile) { . $localProfile }

# A shell launched with no folder starts in the user home on C:.
# An explicit directory, including a Cursor project, stays put.
if ((Get-Location).ProviderPath -eq $HOME) {
    Set-Location D:\
}
