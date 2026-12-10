#!/bin/sh
# While asked, a handler may write its own temporary folder (TMPDIR).
# Speaks the protocol with the shell's own read and printf, as a stock Mac's /bin/sh can.
case $0 in */*) dir=${0%/*} ;; *) dir=. ;; esac
read -r hello <&3
printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
while read -r line <&3; do
  rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
  if printf 'scratch\n' > "$TMPDIR/scratch.txt" && read -r value < "$TMPDIR/scratch.txt"; then
  printf '{"type":"response","id":"%s","wrote":"%s"}\n' "$id" "$value" >&3
  else
  printf '{"type":"response","id":"%s","error":"could not write its temporary folder"}\n' "$id" >&3
  fi
done
