#!/bin/sh
# While asked, a handler can't read a file outside what the build may read, so it reports what it couldn't do.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  if read -r value < "$dir/../secret.txt"; then
  printf '{"type":"response","id":"%s","read":"%s"}\n' "$id" "$value" >&3
  else
  printf '{"type":"response","id":"%s","error":"could not read secret.txt"}\n' "$id" >&3
  fi
done
