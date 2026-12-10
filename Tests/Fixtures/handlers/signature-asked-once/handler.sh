#!/bin/sh
# Says on standard error which signature it's asked for, then answers.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  rest=${line#*\"name\"}; rest=${rest#*\"}; name=${rest%%\"*}
  printf 'asked signature for %s\n' "$name" >&2
  printf '{"type":"response","id":"%s","signature":{"options":{"type":"object","properties":{},"additionalProperties":false},"arguments":{"type":"array","maxItems":0},"used-in":["build"]}}\n' "$id" >&3
done
