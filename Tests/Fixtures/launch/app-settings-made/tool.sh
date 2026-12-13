#!/bin/sh
if [ -d "$HOME/Library/Application Support/com.example.launch-app-settings-made/app-settings" ]; then echo there; else echo missing; fi > "$HOME/seen.txt"
