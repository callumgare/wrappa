#!/bin/sh
# While asked, a handler has no network: a request to a local server never reaches it, and the handler reports what it couldn't do.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  read -r url < "$dir/target.json"; url=${url#\"}; url=${url%\"}
  value=reached
  if /usr/bin/curl -s -f -o /dev/null --max-time 10 "$url"; then
  printf '{"type":"response","id":"%s","network":"%s"}\n' "$id" "$value" >&3
  else
  printf '{"type":"response","id":"%s","error":"could not reach the catalogue"}\n' "$id" >&3
  fi
done
