#!/usr/bin/env bash
# The shell's secrets, as one JSON document. Exits 1 when there are none yet and
# 2 when the keyring is locked.
#
# Filed under "yuki". The shell YukiUI grew out of filed them under
# "illogical-impulse": found there and not here, they are stored again under
# the new name, and the old item goes only once that store has worked.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPLANATION='For storing API keys and other sensitive information'

data=$(secret-tool lookup 'application' 'yuki')
if [[ -z "$data" ]]; then
    old=$(secret-tool lookup 'application' 'illogical-impulse')
    if [[ -n "$old" ]] && printf '%s' "$old" | secret-tool store --label='YukiUI Safe Storage' \
            'application' 'yuki' 'explanation' "$EXPLANATION"; then
        secret-tool clear 'application' 'illogical-impulse'
        data="$old"
    fi
fi
if [[ -z "$data" ]]; then
    if "${SCRIPT_DIR}/is_unlocked.sh"; then
        echo 'not found'
        exit 1
    else
        echo 'locked'
        exit 2
    fi
fi
echo "$data"
