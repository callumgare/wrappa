#!/bin/sh
# Prints a line on standard output, as a tool it ran might, then answers.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  printf 'cabextract: extracting data1.cab\n'
  printf '{"type":"response","id":"%s","signature":{"options":{"type":"object","properties":{},"additionalProperties":false},"arguments":{"type":"array","maxItems":0},"used-in":["build"]}}\n' "$id" >&3
done
