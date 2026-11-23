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

    if (-not $Name) {
        if (-not (Test-Path $venvHome)) {
            Write-Host "(no envs in $venvHome)"
            return
        }
        Get-ChildItem -LiteralPath $venvHome -Directory | Select-Object -ExpandProperty Name
        return
    }

    $activate = Join-Path $venvHome "$Name\Scripts\Activate.ps1"
    if (-not (Test-Path $activate)) {
        Write-Error "venv: not found: $activate"
        return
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
