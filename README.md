# Cross-platform dotfiles

Personal command-line defaults for a new development machine:

- macOS and Linux: modular Zsh configuration
- Windows: native PowerShell profile
- all platforms: shared Git aliases and GitHub sign-in

This repository never stores a Git identity, password, token, SSH private key,
or a plaintext credential helper.

## Quick start

Clone the repository somewhere permanent, then run the platform installer from
the repository root.

### macOS or Linux

```sh
git clone <your-repository-url> ~/src/config
cd ~/src/config
bash setup.sh
exec zsh
```

The script supports Homebrew, `apt`, `dnf`, and `pacman`. Install a package
manager first if your computer has none. It tries to install optional tools
individually, so an unavailable package does not stop setup. During setup,
enter your Git display name and email if they are not already set globally.
These values identify the author of future commits; they are not GitHub login
credentials.

On macOS, setup refreshes Homebrew's formula metadata, then reports the command
path and Homebrew version for each tool it manages. A tool already available on
your `PATH` is skipped, even if Homebrew has a newer version; use `brew
outdated` and `brew upgrade <formula>` when you want to update it.

Python setup reuses an available Python 3.13 interpreter, `pip`, and `pipx`.
It installs only a missing command and does not create or update a dedicated
Python virtual environment.

The installer also attempts to make Zsh your default login shell. It may ask
for your account password through `chsh`; the password is not stored. Close
and reopen the terminal (or log out and back in) after setup for the change to
take effect. If account policy prevents this step, the final summary provides
the manual fallback:

```sh
chsh -s "$(command -v zsh)"
```

On Debian/Ubuntu, the installer runs `sudo apt-get update` before installing
tools. It does not upgrade unrelated system packages by default. On a new
machine where you explicitly want that update, use:

```sh
bash setup.sh --system-upgrade
```

This runs `sudo apt-get update` followed by `sudo apt-get upgrade -y`; it may
update libraries or the kernel and can require a restart. The option is
accepted but intentionally skipped on macOS and non-apt Linux distributions.
On Windows, `-SystemUpgrade` is likewise reported as skipped because it is an
apt-specific operation.

To preview setup without changing the computer:

```sh
bash setup.sh --dry-run
```

Dry-run prints the package installations, backups, symlinks, and Git
configuration it would perform. It can inspect existing files to describe
what would be replaced, but does not install, move, link, configure Git,
change SSH config, start GitHub authentication, or start Grok Remote Control.

### Windows PowerShell

Install Git for Windows and either `winget` (included with current Windows) or
Chocolatey. Then clone the repository and run:

```powershell
git clone <your-repository-url> "$HOME\src\config"
Set-Location "$HOME\src\config"
Set-ExecutionPolicy -Scope Process Bypass -Force
.\setup.ps1
```

The installer prefers a symbolic link for the PowerShell profile. If Windows
disallows it (common when Developer Mode is off), it writes a small loader
profile that sources this repository instead. Both choices receive future
changes from the repository.

## GitHub setup

Use a secure credential store. `credential.helper = store` puts tokens in
plaintext on disk; do not add that setting.

First run the base setup once. Then sign in GitHub as described for your
platform.

### macOS: Git from an SSH session

On a Mac, an HTTPS GitHub login is stored in the login keychain. An SSH
session into that Mac has no window for the keychain prompt, so Git prints
`failed to get: -25308` and then asks for a password. GitHub rejects that
password.

On every macOS run, including a later `bash setup.sh --skip-packages`, the
installer avoids that prompt when a GitHub private key is already on the
machine:

- It adds a `github.com` host to `~/.ssh/config` when that host is missing.
- It rewrites `https://github.com/` and `http://github.com/` to SSH in your
  personal Git config (`~/.gitconfig`). Addresses saved inside each
  repository stay as they are. The shared `.gitconfig` in this repository is
  not changed, so other computers are unaffected.

The key is chosen in this order: the `IdentityFile` already set for
`github.com`, then `~/.ssh/key-github`, `~/.ssh/id_ed25519`, and
`~/.ssh/id_rsa`. If none of those files exist, GitHub stays on HTTPS and the
summary tells you to add a key and rerun setup.

Linux does not rewrite these addresses. A Linux SSH session can ask for
credentials in the terminal. Windows keeps HTTPS as well.

### Sign in the GitHub CLI

#### macOS or Linux

```sh
bash setup.sh --skip-packages --github
```

GitHub CLI opens a browser on that computer. Sign in and approve the request.
When you run setup over SSH, GitHub CLI prints a one-time code and a URL.
Open that URL on a computer that has a browser, enter the code, and approve
GitHub CLI.

The installer then configures the `gh` command and displays the authenticated
account. On Linux, Git also uses HTTPS with GitHub CLI. On macOS, fetch and
push still use the SSH key when one of the key files above exists. Prepare no
token, password, or GitHub webpage configuration beforehand.

#### Windows

Base setup sets `credential.credentialStore` to `dpapi` and leaves
`credential.helper` as Git Credential Manager. Windows Credential Manager
cannot save credentials in an OpenSSH session. The DPAPI store encrypts them
for this Windows user, so the same token works from SSH and from the desktop.

Sign in once after setup. An account already saved in Windows Credential
Manager is not copied into the DPAPI store:

```powershell
git credential-manager github login
```

On the desktop, a browser opens. Over SSH, the command prints a one-time code
and a URL; approve it in a browser on another computer.

To sign GitHub CLI in for `gh` commands, run:

```powershell
.\setup.ps1 -SkipPackages -GitHub
```

That login does not change Git's credential helper. GitHub CLI's own token
still uses the Windows credential vault, so `git pull` over SSH keeps using
the DPAPI login above.

### Create a key

On a Mac, use this when no GitHub private key exists yet. On Linux and
Windows, use SSH only if you prefer SSH-form repository URLs such as
`git@github.com:owner/repository.git`. It performs the same GitHub CLI
login. On macOS and Linux it reuses an existing GitHub key when one of the
files listed above is present, and creates `~/.ssh/id_ed25519` only when none
of those files exist. On Windows it creates `~\.ssh\id_ed25519` only when
that file is missing. It then uploads the public key:

```sh
bash setup.sh --skip-packages --ssh-key
```

```powershell
.\setup.ps1 -SkipPackages -CreateSshKey
```

No manual SSH-key entry in the GitHub webpage is needed. Review the
`ssh-keygen` passphrase prompt before continuing. After the key exists, the
macOS steps above point Git at it.

GitHub CLI login uses the system credential store. On macOS that is Keychain.
On Linux, GitHub CLI uses its supported secure store or asks for a suitable
fallback. On Windows, Git uses the DPAPI store from base setup. Do not add a
`credential.helper = store` setting: it puts tokens in plaintext on disk.
Git fetch and push on macOS do not need that store once the SSH rewrite is
in place.

## Python 3.13, pip, and pipx

Setup reuses a Python 3.13 interpreter already on `PATH`. When none is
present, it uses `uv` to install the latest compatible Python 3.13 release
for the current platform. That interpreter is user-owned and independent of
the operating system Python.

If `pip` is missing, setup installs it for that interpreter. If `pipx` is
missing and `uv` is available, setup runs `uv tool install pipx`. That keeps
`pipx` in its own environment and links the command into `~/.local/bin`,
which is already on the shell path. A uv-managed Python rejects
`pip install --user`. Setup uses that pip command only when `uv` is not
installed.

Verify after restarting the shell:

```sh
python3.13 --version
pipx --version
```

```powershell
python --version
pipx --version
```

Use `uv` for project dependencies. For each project, create an isolated
environment:

```sh
cd path/to/project
uv venv --python 3.13
uv pip install -r requirements.txt
```

On Windows, a newly installed `uv` may not become visible to the current
PowerShell process immediately. If the final summary asks you to restart,
open a new PowerShell window and run `.\setup.ps1 -SkipPackages` once more.

## What is installed

The installers request these productivity tools where their package manager
provides them:

| Tool | Purpose |
| --- | --- |
| `eza` | modern directory listings |
| `bat` | syntax-highlighted file viewing |
| `zoxide` | frecency-based directory jumping |
| `fzf`, `fd`, `ripgrep` | fast fuzzy file/content search |
| `micro` | approachable terminal editor |
| `gh` | GitHub authentication and repository workflows |
| `git-delta` | readable Git diffs |
| `direnv` | project-local environment variables |
| `uv` | Python environments and package management |
| `tmux` | hidden Grok CLI session for Remote Control on macOS and Linux |

`git-delta`, `direnv`, and `uv` are recommendations, not required by the
shell functions. `fzf`, `fd`, `ripgrep`, `bat`, and the Cursor CLI are required
only for the relevant search commands; missing tools show a clear error.
`tmux` is required only to keep the hidden Grok session running.

## Grok Build CLI and Remote Control

Setup checks whether the Grok Build CLI is installed. It does not install
Grok. Remote Control lets a paired phone start and steer sessions on this
computer, but only while an interactive Grok session is running. A one-shot
`grok -p` run does not keep the computer reachable.

The check looks for `grok` on `PATH`, then in `~/.local/bin` (`%USERPROFILE%\.grok\bin`
on Windows). Remote Control needs version 2.0 or later, and the CLI must be
signed in with `grok login`. The desktop app is left alone.

When those checks pass, setup installs a login item that starts one hidden
Grok session:

- macOS: a LaunchAgent that keeps `scripts/grok-remote.sh` running
- Linux: a systemd user service, when systemd is available
- Windows: a logon task that starts `scripts/grok-remote.ps1`

On macOS and Linux the session lives in `tmux` under the name `grok-remote`.
On Windows it runs in a minimized window. The helper does not keep the
computer awake. Sleep still disconnects Remote Control; after the machine
wakes, the session should still be running or start again.

`--skip-packages` still runs this check and login-item setup. `--dry-run`
reports what it would do and does not start Grok or write the login item.

Setup cannot turn Remote Control on or pair a phone. After setup:

1. Sign in with `grok login` if the summary asks. Over SSH, use
   `grok login --device-auth`.
2. Open the hidden session: `tmux attach -t grok-remote` on macOS or Linux,
   or restore the minimized Grok window on Windows.
3. In a full-screen session, run `/remote`, turn Remote Control on, then
   approve the phone when the codes match.

A paired phone can start work only in folders this computer has already
opened. Open those folders in the hidden session before you rely on the
phone. Detach from `tmux` with `Ctrl-b` then `d`; the session keeps running.

## Shell commands

On Zsh and, where practical, PowerShell:

- `ll`, `la`, `tree`: detailed directory listings through `eza`
- `cat`: `bat` when available
- `py`: the system Python command
- `venv [name|path]`: list virtual environments in the current directory, then under `~/venv`, or activate one. A name uses the current directory when both places contain it. A path such as `./.venv` or `~/venv/proj` activates that directory when it has an activate script
- `ftxt [query]` / `ft`: fuzzy full-text search and open the selected location
  in Cursor
- `ffile [query]` / `ff`: fuzzy file/directory search; enter a directory or
  open a file in the system default application
- `idx`: open the current folder in Chrome as a `file://` listing (Chromium or the default browser on Linux; Zsh only)
- `cdd`: enter the most recently changed subdirectory of the current directory
- `..`: go up one level (`z ..` when zoxide is available). PowerShell always; Zsh only when zoxide is installed
- `...`: go up two levels (`z ../..` when zoxide is available)

`zoxide` supplies the `z` directory-jump command. On Zsh and PowerShell, `cd`
becomes `z` when zoxide is available. Exact navigation remains `builtin cd` on
Zsh and `Set-Location` on PowerShell.

## Git defaults

The installer adds this repository's `.gitconfig` as an include in your global
Git config. It provides concise aliases (`git st`, `git lg`, `git ci`, `git
pl`, `git ph`, `git br`, `git sw`), automatic remote tracking on a first push,
and stale remote-branch pruning.

It deliberately does not include the former `git go` shortcut. That command
staged every changed file, committed the fixed message `ok`, and pushed
immediately, which is unsafe for routine work.

Set your identity during setup, or later:

```sh
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

On Windows, base setup sets Git Credential Manager's store to DPAPI
(`credential.credentialStore = dpapi`) so HTTPS credentials survive an
OpenSSH session. For Git servers other than GitHub, configure the platform
credential manager instead of plaintext storage.

## Customization and rollback

- Put machine-specific Zsh values in `~/.zsh/local.zsh`.
- Put machine-specific PowerShell values in `powershell/local.ps1` in your
  local clone. Both paths are ignored by Git.
- Existing Zsh files and PowerShell profiles are backed up under
  `~/.dotfiles-backup/<timestamp>/` before replacement.
- Remove the relevant symlink or PowerShell loader and restore the backup to
  roll back. Remove the Git include with:

```sh
git config --global --unset include.path
```

The prompt color is portable, but terminal-emulator color schemes are not:
macOS Terminal/iTerm2, Linux terminal emulators, and Windows Terminal use
different export formats. Configure the terminal theme separately.
