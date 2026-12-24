#!/bin/bash
# Builds checkwm, installs it in /Applications and (re)starts it.
# Window arrangements are kept, since checkwm saves them when it quits.
set -euo pipefail
cd "$(dirname "$0")/.."

DESTINATION="/Applications/checkwm.app"
./scripts/bundle.sh

# Ask the running copy to quit, and wait so it can put hidden windows back.
if pkill -x checkwm; then
    for _ in {1..50}; do
        pgrep -x checkwm > /dev/null || break
        sleep 0.1
    done
fi
if pgrep -x checkwm > /dev/null; then
    echo "error: checkwm is still running; quit it from its menu and try again." >&2
    exit 1
fi

# Moving, not copying, avoids leaving a second copy for macOS to confuse with this one.
rm -rf "$DESTINATION"
mv build/checkwm.app "$DESTINATION"
open "$DESTINATION"
echo "Installed $DESTINATION"
