#!/usr/bin/env bash
# Looks a region of the screen up with Google Lens while the shell is not running.
shot=$(mktemp --suffix=.png)
trap 'rm -f -- "$shot"' EXIT
region=$(slurp) && grim -g "$region" "$shot" &&
    bash "$HOME/.config/quickshell/${qsConfig:-yuki}/scripts/images/lens-search.sh" "$shot"
