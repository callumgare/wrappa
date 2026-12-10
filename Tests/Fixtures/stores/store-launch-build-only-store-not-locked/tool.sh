#!/bin/sh
lock="$HOME/Library/Application Support/com.example.store-launch-build-only/locks/com.example.store-launch-build-only.downloads"
if /usr/bin/lockf -k -t 0 "$lock" /usr/bin/true 2>/dev/null; then echo free; else echo held; fi > "$HOME/seen.txt"
