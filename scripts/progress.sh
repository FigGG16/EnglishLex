#!/bin/bash
set -eu
stamp="$(date '+%F %T %Z %z')"
printf '\n- %s %s %s %s\n' "$stamp" "$1" "$2" "$3" >>docs/STATUS.md
printf '\n%s / %s %s / %s\n' "$stamp" "$1" "$2" "$3" >>docs/HANDOFF.md
