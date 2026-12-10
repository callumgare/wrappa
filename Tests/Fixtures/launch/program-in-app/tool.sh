#!/bin/sh
{ pwd -P; for a in "$@"; do printf '%s\n' "$a"; done; } > "$HOME/ran.txt"
