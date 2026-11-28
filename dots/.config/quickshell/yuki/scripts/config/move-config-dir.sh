#!/usr/bin/env bash
# Moves the shell's settings from ~/.config/illogical-impulse, where the shell
# YukiUI grew out of kept them, to ~/.config/yuki, beside the plugins and
# desktops a person added. Run by the installer before it copies anything, and
# by the shell when it finds no settings where it looks now.
#
# Safe to run again. What is already in the new place is never written over:
# an entry that would land on one is left where it was, said on stderr, and the
# old folder then stays, so nothing is lost and the exit status says so.
#
# Plugin settings go to plugin-settings: the new folder's plugins holds the
# plugins themselves, a folder each, and one settings file among them would read
# as a plugin that does not load.

set -u

config="${XDG_CONFIG_HOME:-$HOME/.config}"
old="$config/illogical-impulse"
new="$config/yuki"

if [[ ! -d "$old" || -L "$old" ]]; then
  exit 0
fi

status=0
mkdir -p -- "$new" || exit 1

# Moves one entry, merging a folder into one already there.
function move() {
  local from="$1" to="$2" child
  if [[ ! -e "$to" && ! -L "$to" ]]; then
    mv -- "$from" "$to" || status=1
    return
  fi
  if [[ -d "$from" && ! -L "$from" && -d "$to" ]]; then
    shopt -s nullglob dotglob
    for child in "$from"/*; do
      move "$child" "$to/${child##*/}"
    done
    shopt -u nullglob dotglob
    rmdir -- "$from" 2> /dev/null || true
    return
  fi
  printf '%s already exists, %s is left where it is\n' "$to" "$from" >&2
  status=1
}

# Where an entry of the old folder belongs in the new one.
function target_of() {
  local name="$1"
  if [[ "$name" == plugins ]]; then
    printf '%s/plugin-settings' "$new"
  else
    printf '%s/%s' "$new" "$name"
  fi
}

shopt -s nullglob dotglob
for entry in "$old"/*; do
  move "$entry" "$(target_of "${entry##*/}")"
done
shopt -u nullglob dotglob

# The installer's list of what it wrote, which it removes again on uninstall,
# names files by where they were.
list="$new/installed_listfile"
if [[ -f "$list" ]]; then
  rewritten="$(mktemp "$list.XXXXXX")" || exit 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$old/plugins/"* ]]; then
      line="$new/plugin-settings/${line#"$old/plugins/"}"
    elif [[ "$line" == "$old/"* ]]; then
      line="$new/${line#"$old/"}"
    fi
    printf '%s\n' "$line"
  done < "$list" > "$rewritten"
  chmod --reference="$list" -- "$rewritten" 2> /dev/null || true
  mv -- "$rewritten" "$list" || status=1
fi

if ! rmdir -- "$old" 2> /dev/null; then
  printf '%s still holds what could not be moved\n' "$old" >&2
  status=1
fi
exit "$status"
