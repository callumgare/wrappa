#!/bin/sh
# Answers one request, then exits.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
printf 'handler started\n' >&2
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
read -r line <&3 || exit 0
rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
printf '{"type":"response","id":"%s","signature":{"options":{"type":"object","properties":{},"additionalProperties":false},"arguments":{"type":"array","maxItems":0},"used-in":["build"]}}\n' "$id" >&3
exit 0
