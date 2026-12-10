#!/bin/sh
# Run by the fixture runner in the case's copy, before planning, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
# zstd's first bytes, 28 b5 2f fd, then anything.
printf '\050\265\057\375 not really zstd' > data.bin
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
cd src && bsdtar -czf ../game.tar.gz Drift
