#!/bin/sh
# While asked, a handler writes nothing outside its own temporary folder, even where the build may read: it reports what it couldn't do, and nothing is written.
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  value=written
  if printf 'written\n' > "$dir/written.txt"; then
  printf '{"type":"response","id":"%s","wrote":"%s"}\n' "$id" "$value" >&3
  else
  printf '{"type":"response","id":"%s","error":"could not write written.txt"}\n' "$id" >&3
  fi
done
