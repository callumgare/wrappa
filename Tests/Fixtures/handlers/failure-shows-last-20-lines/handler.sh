#!/bin/sh
# Writes 25 lines to standard error, then refuses.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  n=1
  while [ $n -le 25 ]; do
    if [ $n -lt 10 ]; then printf 'out-0%s\n' $n >&2; else printf 'out-%s\n' $n >&2; fi
    n=$((n + 1))
  done
  printf '{"type":"response","id":"%s","error":"it went wrong"}\n' "$id" >&3
done
