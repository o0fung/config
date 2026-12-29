# Completion is interactive-only and loads after VENV_HOME is established.
[[ -o interactive ]] || return
autoload -Uz compinit
zsh_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
mkdir -p "$zsh_cache_dir"
compinit -d "$zsh_cache_dir/zcompdump"

_venv() {
  local name place entries cur
  local -a matches

  # Same path rule as venv(): a slash, a backslash, a leading tilde, or
  # "." / ".." is a directory. A bare name such as .venv stays in the list.
  cur="${words[CURRENT]}"
  if [[ "$cur" == */* || "$cur" == *\\* || "$cur" == \~* || "$cur" == "." || "$cur" == ".." ]]; then
    _files -/
    return
  fi

  # Same order and labels as venv with no name: this directory, then home.
  entries="$(_venv_entries)"
  [[ -n "$entries" ]] || return
  while IFS=$'\t' read -r name place; do
    [[ -n "$name" ]] || continue
    matches+=("${name}:${place}")
  done <<< "$entries"
  (( ${#matches} )) || return
  _describe -V -t venvs 'virtual environments' matches
}
compdef _venv venv
