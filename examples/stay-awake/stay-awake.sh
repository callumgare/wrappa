#!/bin/sh
# Keeps the Mac awake until you press Stop.

# caffeinate stops on its own when this script ends (-w).
caffeinate -d -i -w $$ &

osascript -e 'display dialog "Your Mac will stay awake until you press Stop." buttons {"Stop"} default button "Stop" with title "Stay Awake"' >/dev/null
