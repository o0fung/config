#!/usr/bin/env bash
# Set up the shared command-line configuration on macOS or Linux.
#
# Usage:
#   ./setup.sh [--skip-packages] [--system-upgrade] [--github] [--ssh-key] [--dry-run]
#
# The script creates symlinks, updates this user's Git configuration, and on
# macOS points GitHub at an SSH key so pull and push work without Keychain.
# Existing dotfiles are moved to a dated backup before a link is created.

set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$HOME/.local/bin:$PATH"
SKIP_PACKAGES=false
LINK_GITHUB=false
CREATE_SSH_KEY=false
DRY_RUN=false
SYSTEM_UPGRADE=false
DONE=()
SKIPPED=()
PENDING=()

add_status() {
  local category="$1"
  local message="$2"
  case "$category" in
    done) DONE+=("$message") ;;
    skipped) SKIPPED+=("$message") ;;
    pending) PENDING+=("$message") ;;
  esac
}

print_summary() {
  local item
  printf '\nSetup summary\nDone:\n'
  if ((${#DONE[@]})); then
    for item in "${DONE[@]}"; do printf '  - %s\n' "$item"; done
  else
    printf '  - Nothing was changed.\n'
  fi
  printf 'Skipped:\n'
  if ((${#SKIPPED[@]})); then
    for item in "${SKIPPED[@]}"; do printf '  - %s\n' "$item"; done
  else
    printf '  - Nothing.\n'
  fi
  printf 'Still to do:\n'
  if ((${#PENDING[@]})); then
    for item in "${PENDING[@]}"; do printf '  - %s\n' "$item"; done
  else
    printf '  - Nothing.\n'
  fi
}

usage() {
  sed -n '1,12p' "$0"
}

run() {
  if "$DRY_RUN"; then
    printf '+'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

while (($#)); do
  case "$1" in
    --skip-packages) SKIP_PACKAGES=true ;;
    --github) LINK_GITHUB=true ;;
    --ssh-key) CREATE_SSH_KEY=true; LINK_GITHUB=true ;;
    --dry-run) DRY_RUN=true ;;
    --system-upgrade) SYSTEM_UPGRADE=true ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

package_command_path() {
  # Package names differ from their executable names on some platforms. Check
  # the command users will run so an existing system or third-party install is
  # retained instead of installing a duplicate through the package manager.
  case "$1" in
    ripgrep) command -v rg ;;
    fd|fd-find) command -v fd || command -v fdfind ;;
    bat) command -v bat || command -v batcat ;;
    gh|github-cli) command -v gh ;;
    git-delta) command -v delta ;;
    *) command -v "$1" ;;
  esac
}

package_command_is_available() {
  package_command_path "$1" >/dev/null 2>&1
}

brew_formula_version() {
  brew list --versions "$1" 2>/dev/null | awk '{ $1 = ""; sub(/^ /, ""); print }'
}

print_brew_tool_report() {
  local package command_path formula_version availability formula_status

  printf '\nManaged tool report\n'
  for package in "$@"; do
    command_path="$(package_command_path "$package" 2>/dev/null || true)"
    formula_version="$(brew_formula_version "$package" || true)"
    if [[ -n "$command_path" ]]; then
      availability="available at $command_path"
    else
      availability='missing from PATH'
    fi
    if [[ -n "$formula_version" ]]; then
      formula_status="Homebrew version $formula_version"
    else
      formula_status='not installed by Homebrew'
    fi
    printf '  %-12s %s; %s\n' "$package" "$availability" "$formula_status"
  done
}

install_packages() {
  local manager
  local -a packages

  if command -v brew >/dev/null; then
    manager=brew
    packages=(zsh git fzf ripgrep fd bat eza zoxide micro gh git-delta direnv uv)
  elif command -v apt-get >/dev/null; then
    manager=apt
    packages=(zsh git fzf ripgrep fd-find bat eza zoxide micro gh git-delta direnv uv)
  elif command -v dnf >/dev/null; then
    manager=dnf
    packages=(zsh git fzf ripgrep fd-find bat eza zoxide micro gh git-delta direnv uv)
  elif command -v pacman >/dev/null; then
    manager=pacman
    packages=(zsh git fzf ripgrep fd bat eza zoxide micro github-cli git-delta direnv uv)
  else
    printf 'No supported package manager found. Install the tools listed in README.md manually.\n' >&2
    add_status skipped 'Package installation: no supported package manager'
    return
  fi

  # Packages are independent: an unavailable optional package must not prevent
  # installation of the usable base configuration or the remaining tools.
  if [[ "$manager" == brew ]]; then
    if run brew update; then
      if "$DRY_RUN"; then
        add_status pending 'Would refresh Homebrew formula metadata'
      else
        add_status done 'Refreshed Homebrew formula metadata'
      fi
    else
      printf 'Could not refresh Homebrew formula metadata; continuing with installed data.\n' >&2
      add_status skipped 'Homebrew formula metadata refresh failed'
    fi
    print_brew_tool_report "${packages[@]}"
  elif [[ "$manager" == apt ]]; then
    # Refresh package metadata before installing. A full system upgrade is
    # deliberately opt-in because it can update unrelated libraries or the
    # kernel and may require a restart on an otherwise usable computer.
    if run sudo apt-get update; then
      if "$DRY_RUN"; then
        add_status pending 'Would refresh apt package metadata'
      else
        add_status done 'Refreshed apt package metadata'
      fi
    else
      printf 'Could not refresh apt package metadata; continuing with the existing cache.\n' >&2
      add_status skipped 'apt package metadata refresh failed'
    fi
    if "$SYSTEM_UPGRADE"; then
      if run sudo apt-get upgrade -y; then
        if "$DRY_RUN"; then
          add_status pending 'Would upgrade installed apt packages'
        else
          add_status done 'Upgraded installed apt packages'
        fi
      else
        printf 'System upgrade failed; continuing with tool installation.\n' >&2
        add_status skipped 'apt system upgrade failed'
      fi
    fi
  elif "$SYSTEM_UPGRADE"; then
    printf '--system-upgrade only applies to apt-based Linux systems.\n' >&2
    add_status skipped 'System upgrade: unsupported package manager'
  fi
  printf 'Installing optional productivity tools with %s...\n' "$manager"
  local package
  for package in "${packages[@]}"; do
    if package_command_is_available "$package"; then
      printf 'Already available, skipped: %s\n' "$package"
      add_status skipped "Already available: $package"
      continue
    fi
    if case "$manager" in
      brew) run brew install "$package" ;;
      apt) run sudo apt-get install -y "$package" ;;
      dnf) run sudo dnf install -y "$package" ;;
      pacman) run sudo pacman -S --needed --noconfirm "$package" ;;
    esac
    then
      if "$DRY_RUN"; then
        add_status pending "Would install: $package"
      else
        add_status done "Installed: $package"
      fi
    else
      printf 'Skipped unavailable package: %s\n' "$package" >&2
      add_status skipped "Package unavailable or failed: $package"
    fi
  done
}

python_313_path() {
  local candidate candidate_path
  for candidate in python3.13 python3 python; do
    candidate_path="$(command -v "$candidate" 2>/dev/null || true)"
    [[ -n "$candidate_path" ]] || continue
    if "$candidate_path" -c 'import sys; raise SystemExit(sys.version_info[:2] != (3, 13))'; then
      printf '%s\n' "$candidate_path"
      return
    fi
  done

  if command -v uv >/dev/null 2>&1; then
    candidate_path="$(uv python find 3.13 2>/dev/null || true)"
    if [[ -n "$candidate_path" ]] &&
      "$candidate_path" -c 'import sys; raise SystemExit(sys.version_info[:2] != (3, 13))'; then
      printf '%s\n' "$candidate_path"
      return
    fi
  fi
  return 1
}

setup_python() {
  local python_path

  # Reuse global tooling first. Only bootstrap uv and Python when 3.13 is
  # absent, then install pip and pipx individually if their commands are also
  # missing. This avoids a duplicate environment-local Python toolchain.
  python_path="$(python_313_path || true)"
  if [[ -n "$python_path" ]]; then
    add_status skipped "Python 3.13 already available: $python_path"
  else
    if ! command -v uv >/dev/null 2>&1; then
      if command -v curl >/dev/null 2>&1; then
        if run bash -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'; then
          hash -r
          if "$DRY_RUN"; then
            add_status pending 'Would install uv from Astral'
          else
            add_status done 'Installed uv from Astral'
          fi
        else
          add_status skipped 'Could not install uv'
          return
        fi
      else
        printf 'uv and curl are unavailable; Python 3.13 setup was skipped.\n' >&2
        add_status pending 'Install uv, then rerun setup to configure Python 3.13'
        return
      fi
    fi

    if [[ "$DRY_RUN" != true ]] && ! command -v uv >/dev/null 2>&1; then
      add_status pending 'Restart the shell so uv is on PATH, then rerun setup'
      return
    fi
    if run uv python install --default 3.13; then
      if "$DRY_RUN"; then
        add_status pending 'Would install default Python 3.13 with uv'
        python_path=python3.13
      else
        python_path="$(python_313_path || true)"
        add_status done "Installed Python 3.13: $python_path"
      fi
    else
      add_status skipped 'Could not install Python 3.13'
      return
    fi
  fi

  if command -v pip >/dev/null 2>&1 || command -v pip3 >/dev/null 2>&1; then
    add_status skipped 'pip is already available'
  elif run "$python_path" -m ensurepip --upgrade; then
    if "$DRY_RUN"; then
      add_status pending 'Would install pip for Python 3.13'
    else
      add_status done 'Installed pip for Python 3.13'
    fi
  else
    add_status skipped 'Could not install pip for Python 3.13'
  fi

  if command -v pipx >/dev/null 2>&1; then
    add_status skipped 'pipx is already available'
  elif command -v uv >/dev/null 2>&1; then
    # A uv-managed Python rejects pip install --user. uv tool installs pipx
    # in its own environment and links the command into ~/.local/bin.
    if run uv tool install pipx; then
      if "$DRY_RUN"; then
        add_status pending 'Would install pipx with uv'
      else
        add_status done 'Installed pipx with uv'
      fi
    else
      add_status skipped 'Could not install pipx'
    fi
  elif run "$python_path" -m pip install --user pipx &&
    run "$python_path" -m pipx ensurepath; then
    if "$DRY_RUN"; then
      add_status pending 'Would install pipx and configure its application path'
    else
      add_status done 'Installed pipx and configured its application path'
    fi
  else
    add_status skipped 'Could not install pipx'
  fi
}

configure_default_zsh() {
  local zsh_path current_shell current_user listed_shell
  local zsh_is_approved=false

  # A login shell is an account-level setting, distinct from the shell running
  # this installer. Use only a Zsh executable approved in /etc/shells, then
  # change the current user's future sessions through chsh.
  zsh_path="$(command -v zsh 2>/dev/null || true)"
  if [[ -z "$zsh_path" ]]; then
    add_status pending 'Install Zsh, then rerun setup to make it the default shell'
    return
  fi
  if [[ ! -r /etc/shells ]]; then
    add_status pending 'Confirm Zsh is an approved login shell, then run chsh manually'
    return
  fi
  while IFS= read -r listed_shell; do
    [[ "$listed_shell" == "$zsh_path" ]] && zsh_is_approved=true
  done < /etc/shells
  if ! "$zsh_is_approved" && [[ -x /bin/zsh ]]; then
    while IFS= read -r listed_shell; do
      if [[ "$listed_shell" == /bin/zsh ]]; then
        zsh_path=/bin/zsh
        zsh_is_approved=true
        break
      fi
    done < /etc/shells
  fi
  if ! "$zsh_is_approved"; then
    add_status pending "Add $zsh_path to /etc/shells, then run: chsh -s $zsh_path"
    return
  fi

  current_user="$(id -un)"
  case "$(uname -s)" in
    Darwin) current_shell="$(dscl . -read "/Users/$current_user" UserShell 2>/dev/null | awk '/UserShell:/ {print $2}')" ;;
    Linux) current_shell="$(getent passwd "$current_user" | cut -d: -f7)" ;;
    *) add_status skipped 'Default shell configuration: unsupported platform'; return ;;
  esac
  if [[ "$current_shell" == "$zsh_path" ]]; then
    add_status done "Default login shell is already Zsh: $zsh_path"
    return
  fi
  if "$DRY_RUN"; then
    add_status pending "Would change the default login shell to: $zsh_path"
    return
  fi
  if [[ ! -t 0 ]] || ! command -v chsh >/dev/null 2>&1; then
    add_status pending "Run interactively: chsh -s $zsh_path"
    return
  fi
  if chsh -s "$zsh_path"; then
    add_status done "Changed default login shell to Zsh: $zsh_path"
  else
    add_status pending "Could not change login shell; run: chsh -s $zsh_path"
  fi
}

link_file() {
  local source_file="$1"
  local target_file="$2"
  local backup_dir="${HOME}/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

  if [[ -L "$target_file" && "$(readlink "$target_file")" == "$source_file" ]]; then
    printf 'Already linked: %s\n' "$target_file"
    add_status done "Already linked: $target_file"
    return
  fi
  if [[ -e "$target_file" || -L "$target_file" ]]; then
    run mkdir -p "$backup_dir"
    run mv "$target_file" "$backup_dir/"
    printf 'Backed up %s to %s\n' "$target_file" "$backup_dir"
  fi
  run ln -s "$source_file" "$target_file"
  printf 'Linked %s\n' "$target_file"
  if "$DRY_RUN"; then
    add_status pending "Would link: $target_file"
  else
    add_status done "Linked: $target_file"
  fi
}

configure_git() {
  run git config --global include.path "$REPO_DIR/.gitconfig"
  if "$DRY_RUN"; then
    add_status pending 'Would include shared Git configuration'
    add_status pending 'Git identity not checked during dry run'
    return
  fi
  add_status done 'Included shared Git configuration'
  if [[ -z "$(git config --global --get user.name || true)" && -t 0 ]]; then
    read -r -p "Git display name (leave blank to configure later): " git_name
    if [[ -n "$git_name" ]]; then
      run git config --global user.name "$git_name"
    fi
  fi
  if [[ -z "$(git config --global --get user.email || true)" && -t 0 ]]; then
    read -r -p "Git email (leave blank to configure later): " git_email
    if [[ -n "$git_email" ]]; then
      run git config --global user.email "$git_email"
    fi
  fi
  if [[ -n "$(git config --global --get user.name || true)" ]]; then
    add_status done 'Git display name is configured'
  else
    add_status pending 'Set Git display name: git config --global user.name "Your Name"'
  fi
  if [[ -n "$(git config --global --get user.email || true)" ]]; then
    add_status done 'Git email is configured'
  else
    add_status pending 'Set Git email: git config --global user.email "you@example.com"'
  fi
}

# Pick the private key GitHub SSH should use.
# An existing github.com IdentityFile wins, then the names this setup creates
# or already uses on this Mac. The first file that exists is the one we keep.
github_ssh_key_path() {
  local config="${HOME}/.ssh/config"
  local raw expanded candidate

  if [[ -f "$config" ]]; then
    raw="$(awk '
      $1 == "Host" {
        selected = 0
        for (i = 2; i <= NF; i++) if ($i == "github.com") selected = 1
      }
      selected && $1 == "IdentityFile" { print $2; exit }
    ' "$config")"
    raw="${raw#\"}"
    raw="${raw%\"}"
    if [[ -n "$raw" ]]; then
      expanded="${raw/#\~/$HOME}"
      if [[ -f "$expanded" ]]; then
        printf '%s\n' "$expanded"
        return 0
      fi
    fi
  fi

  for candidate in \
    "${HOME}/.ssh/key-github" \
    "${HOME}/.ssh/id_ed25519" \
    "${HOME}/.ssh/id_rsa"
  do
    if [[ -f "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# Show ~/.ssh/... when the key is inside this home directory.
# A slash-pattern replacement treats "." as "any character", so a home path
# that contains a dot is left unchanged. Prefix removal compares the text.
github_ssh_identity() {
  local key_file="$1"
  if [[ "$key_file" == "$HOME/"* ]]; then
    printf '~/%s\n' "${key_file#"$HOME"/}"
  else
    printf '%s\n' "$key_file"
  fi
}

github_host_in_config() {
  awk '
    $1 == "Host" {
      for (i = 2; i <= NF; i++) if ($i == "github.com") found = 1
    }
    END { exit !found }
  ' "$1"
}

ensure_github_ssh_host() {
  local key_file="$1"
  local ssh_dir="${HOME}/.ssh"
  local ssh_config="${ssh_dir}/config"
  local identity
  identity="$(github_ssh_identity "$key_file")"

  if [[ -f "$ssh_config" ]] && github_host_in_config "$ssh_config"; then
    add_status done 'GitHub SSH host already configured'
    return
  fi

  mkdir -p "$ssh_dir"
  chmod 700 "$ssh_dir"
  if [[ ! -f "$ssh_config" ]]; then
    touch "$ssh_config"
    chmod 600 "$ssh_config"
  elif [[ -s "$ssh_config" ]] && [[ "$(tail -c 1 "$ssh_config" | wc -l | tr -d ' ')" -eq 0 ]]; then
    # Keep the new Host block from sticking to a file that has no final newline.
    printf '\n' >> "$ssh_config"
  fi
  cat >> "$ssh_config" <<EOF

# GitHub over SSH. The macOS login keychain cannot prompt in an SSH session
# (error -25308), so Git must not ask Keychain for github.com.
Host github.com
    HostName github.com
    User git
    IdentityFile ${identity}
    IdentitiesOnly yes
EOF
  add_status done "Configured GitHub SSH host: ${identity}"
}

ensure_github_url_rewrite() {
  local prefix
  local added=false
  local -a prefixes=("https://github.com/" "http://github.com/")

  for prefix in "${prefixes[@]}"; do
    if git config --global --get-all 'url.git@github.com:.insteadof' 2>/dev/null | grep -Fxq -- "$prefix"; then
      continue
    fi
    git config --global --add 'url.git@github.com:.insteadOf' "$prefix"
    added=true
  done
  if "$added"; then
    add_status done 'Rewrote GitHub https and http URLs to SSH'
  else
    add_status done 'GitHub https and http URLs already use SSH'
  fi
}

# macOS Keychain returns "failed to get: -25308" when Git runs over SSH,
# because that session cannot show the Allow dialog. Rewrite GitHub web URLs
# to SSH once a private key is present. Linux can prompt in the terminal, so
# it keeps HTTPS. Skip quietly there.
configure_macos_github_ssh() {
  local key_file

  [[ "$(uname -s)" == Darwin ]] || return 0

  key_file="$(github_ssh_key_path || true)"
  if [[ -z "$key_file" ]]; then
    if "$DRY_RUN" && "$CREATE_SSH_KEY"; then
      add_status pending 'Would create ~/.ssh/id_ed25519, point github.com at it, and rewrite GitHub web URLs to SSH'
      return
    fi
    add_status pending 'Add a GitHub SSH key (~/.ssh/key-github or ~/.ssh/id_ed25519), then rerun setup so Git works in an SSH session'
    return
  fi

  if "$DRY_RUN"; then
    add_status pending "Would point github.com SSH at $(github_ssh_identity "$key_file") and rewrite GitHub web URLs to SSH"
    return
  fi

  ensure_github_ssh_host "$key_file"
  ensure_github_url_rewrite
}

link_github() {
  command -v gh >/dev/null || {
    printf 'GitHub CLI is not installed; rerun after installing gh.\n' >&2
    add_status pending 'Install GitHub CLI, then rerun with --github'
    return
  }
  if "$DRY_RUN"; then
    add_status pending 'Would authenticate GitHub CLI and configure Git HTTPS access'
    "$CREATE_SSH_KEY" && add_status pending 'Would create/upload an SSH key'
    return
  fi
  if ! gh auth status >/dev/null 2>&1; then
    # Over SSH, a browser would open on the device being configured.
    # A closed stdin makes GitHub CLI print a one-time code and URL and
    # wait; finish that login in a browser on another computer.
    if [[ -n ${SSH_CONNECTION:-} || -n ${SSH_CLIENT:-} || -n ${SSH_TTY:-} ]]; then
      printf 'Copy the one-time code, open the URL on a computer that has a browser, and approve GitHub CLI.\n'
      run gh auth login --hostname github.com --git-protocol https --web < /dev/null
    else
      run gh auth login --git-protocol https --web
    fi
  fi
  run gh auth setup-git

  if "$CREATE_SSH_KEY"; then
    local key_file
    # Reuse a key already used for GitHub. Create the default name only when
    # none of the known private keys exist, so a later run does not upload a
    # second key beside ~/.ssh/key-github.
    key_file="$(github_ssh_key_path || true)"
    if [[ -z "$key_file" ]]; then
      key_file="${HOME}/.ssh/id_ed25519"
      run mkdir -p "${HOME}/.ssh"
      run chmod 700 "${HOME}/.ssh"
      run ssh-keygen -t ed25519 -f "$key_file" -C "$(git config --global --get user.email || true)"
    fi
    run gh ssh-key add "${key_file}.pub" --title "$(hostname)-$(date +%F)"
    add_status done 'Uploaded SSH public key to GitHub'
  fi
  run gh auth status
  add_status done 'Authenticated GitHub CLI and configured Git HTTPS access'
}

if ! "$SKIP_PACKAGES"; then
  install_packages
else
  add_status skipped 'Package installation requested to be skipped'
fi
configure_default_zsh
setup_python

link_file "$REPO_DIR/.zsh" "$HOME/.zsh"
link_file "$REPO_DIR/.zshrc" "$HOME/.zshrc"
link_file "$REPO_DIR/.zprofile" "$HOME/.zprofile"
configure_git
"$LINK_GITHUB" && link_github
if ! "$LINK_GITHUB"; then
  add_status pending 'Connect GitHub: rerun with --skip-packages --github or --ssh-key'
fi
configure_macos_github_ssh

print_summary
printf '\nRestart Zsh to load the configuration.\n'
