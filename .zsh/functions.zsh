# Personal shell workflows. Set VENV_HOME before loading this file to use a
# virtual-environment directory other than ~/venv.
: "${VENV_HOME:=$HOME/venv}"

_require_commands() {
  local command_name
  for command_name in "$@"; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
      print -u2 -- "Missing required command: $command_name"
      return 1
    fi
  done
}

_bat_command() {
  command -v bat >/dev/null 2>&1 && { print -r -- bat; return; }
  command -v batcat >/dev/null 2>&1 && { print -r -- batcat; return; }
  return 1
}

_fd_command() {
  command -v fd >/dev/null 2>&1 && { print -r -- fd; return; }
  command -v fdfind >/dev/null 2>&1 && { print -r -- fdfind; return; }
  return 1
}

_open_file() {
  case "$(uname -s)" in
    Darwin) open -- "$1" ;;
    Linux) xdg-open -- "$1" ;;
    *) print -u2 'Opening files is unsupported on this platform.'; return 1 ;;
  esac
}

# Print "name<TAB>place" for each virtual environment.
# A virtual environment is a directory with a readable bin/activate. The search
# is one level deep and includes hidden names such as .venv.
# Order is the activation priority: this directory, then $VENV_HOME. When the
# shell is already in $VENV_HOME, those directories are the home store and are
# emitted only as home, so one environment is not listed twice.
_venv_entries() {
  local dir
  local home_root="${VENV_HOME:a}"

  if [[ "${PWD:a}" != "$home_root" ]]; then
    for dir in *(ND/); do
      [[ -r "$dir/bin/activate" ]] || continue
      print -r -- "${dir:t}"$'\tthis directory'
    done
  fi

  [[ -d "$home_root" ]] || return 0
  for dir in "$home_root"/*(ND/); do
    [[ -r "$dir/bin/activate" ]] || continue
    print -r -- "${dir:t}"$'\thome'
  done
  return 0
}

# venv [name|path]
# Without an argument, list environments in this directory, then in $VENV_HOME.
# A single path segment is a name: this directory wins, then $VENV_HOME.
# A path activates that directory when it contains bin/activate.
# ".venv" is a name; "./.venv" is a path. Deactivate first so environments
# do not nest.
venv() {
  local env="$1"
  local name place activate entries root
  local -a here home

  if [[ -z "$env" ]]; then
    entries="$(_venv_entries)"
    if [[ -n "$entries" ]]; then
      while IFS=$'\t' read -r name place; do
        [[ -n "$name" ]] || continue
        if [[ "$place" == "home" ]]; then
          home+=("$name")
        else
          here+=("$name")
        fi
      done <<< "$entries"
    fi
    if (( ${#here} == 0 && ${#home} == 0 )); then
      print -r -- "(no virtual environments in this directory or in $VENV_HOME)"
      return 0
    fi
    if (( ${#here} )); then
      print -r -- "this directory"
      for name in "${here[@]}"; do
        print -r -- "  $name"
      done
    fi
    if (( ${#home} )); then
      print -r -- "home ($VENV_HOME)"
      for name in "${home[@]}"; do
        print -r -- "  $name"
      done
    fi
    return 0
  fi

  # A slash, a backslash, a leading tilde, or "." / ".." is a directory.
  # ".venv" has none of those, so it stays a name looked up in this
  # directory and then in $VENV_HOME.
  if [[ "$env" == */* || "$env" == *\\* || "$env" == \~* || "$env" == "." || "$env" == ".." ]]; then
    root="$env"
    # Expand a quoted leading ~ before :a. An unquoted ~/... is already
    # expanded by the shell. :a makes the path absolute and collapses
    # "." / ".." and a trailing slash, so the directory is fixed before
    # deactivate runs.
    if [[ "$root" == "~" ]]; then
      root="$HOME"
    elif [[ "$root" == "~/"* ]]; then
      # ${root#\~/} keeps the tilde literal. An unescaped ~/ is expanded
      # before the prefix is removed, so the leading "~/" would stay.
      root="$HOME/${root#\~/}"
    fi
    root="${root:a}"
    activate="$root/bin/activate"
    if [[ ! -r "$activate" ]]; then
      print -u2 -- "venv: not a virtual environment: $env"
      return 1
    fi
  else
    # First match wins. _venv_entries lists this directory before the home store.
    entries="$(_venv_entries)"
    if [[ -n "$entries" ]]; then
      while IFS=$'\t' read -r name place; do
        [[ "$name" == "$env" ]] || continue
        if [[ "$place" == "home" ]]; then
          activate="$VENV_HOME/$name/bin/activate"
        else
          activate="$PWD/$name/bin/activate"
        fi
        break
      done <<< "$entries"
    fi
    if [[ ! -r "$activate" ]]; then
      print -u2 -- "venv: not found in this directory or in $VENV_HOME: $env"
      return 1
    fi
  fi
  if (( ${+VIRTUAL_ENV} )) && typeset -f deactivate >/dev/null; then
    deactivate
  fi
  source "$activate"
}

# ftxt [query]
# fzf reloads ripgrep results whenever the query changes, previews the matched
# line with bat, and replaces itself with Cursor only after Enter is pressed.
ftxt() {
  local initial_query="$*"
  local bat_command
  _require_commands fzf rg cursor || return
  bat_command="$(_bat_command)" || { print -u2 'ftxt also requires bat.'; return 1; }

  fzf --ansi --disabled --query "$initial_query" \
    --prompt 'rg> ' \
    --delimiter ':' --with-nth 3.. \
    --bind "change:reload:( [[ -n {q} ]] && rg --line-number --no-heading --hidden --glob '!.git/*' --color=always --smart-case -- {q} || true )" \
    --preview "$bat_command --color=always --style=numbers --highlight-line {2} {1}" \
    --bind 'enter:become(cursor --goto {1}:{2})'
}
alias ft='ftxt'

# ffile [query]
# Search files and directories, then either navigate to a directory or open a
# selected file. Add the containing directory to zoxide only when it exists.
ffile() {
  local query="${1-}"
  local selected directory fd_command
  _require_commands fzf || return
  fd_command="$(_fd_command)" || { print -u2 'ffile requires fd.'; return 1; }

  selected="$(
    fzf --exit-0 --scheme=path --tiebreak=begin,length \
      --prompt 'files> ' --query "$query" \
      --bind "start:reload:$fd_command -t f -t d --exclude .git --exclude node_modules --exclude dist --exclude build . 2>/dev/null"
  )" || return
  [[ -n "$selected" ]] || return

  selected="${selected%$'\r'}"
  selected="${selected:a}"
  if [[ -d "$selected" ]]; then
    directory="$selected"
  else
    directory="${selected:h}"
  fi
  command -v zoxide >/dev/null 2>&1 && zoxide add -- "$directory"
  builtin cd -- "$directory" || return
  [[ -f "$selected" ]] && _open_file "$selected"
}
alias ff='ffile'
