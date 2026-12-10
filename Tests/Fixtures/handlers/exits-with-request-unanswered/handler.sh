#!/bin/sh
# Reads a request, then gives up without answering.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
read -r line <&3
printf 'giving up: the catalogue is missing\n' >&2
exit 1
