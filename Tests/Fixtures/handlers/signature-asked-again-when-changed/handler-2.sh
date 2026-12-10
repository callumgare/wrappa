#!/bin/sh
# The handler changed: its signature now says it can be used at launch too.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  printf 'asked again\n' >&2
  printf '{"type":"response","id":"%s","signature":{"options":{"type":"object","properties":{},"additionalProperties":false},"arguments":{"type":"array","maxItems":0},"used-in":["build","launch"]}}\n' "$id" >&3
done
