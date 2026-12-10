#!/bin/sh
"$1" --tag=lines-"$2" daemonize lines 3 0.4s "$HOME/lines.txt"
exit 5
