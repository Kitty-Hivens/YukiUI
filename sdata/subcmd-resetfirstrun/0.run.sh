# This script is meant to be sourced.
# It's not for directly running.

# shellcheck shell=bash

try move_core_confdir
try rm "${FIRSTRUN_FILE}"
