#!/bin/sh
if [ -d "$HOME/Library/Application Support/com.example.launch-wrapp-settings-made/wrapp-settings" ]; then echo there; else echo missing; fi > "$HOME/seen.txt"
