#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
# zstd's first bytes, 28 b5 2f fd, then anything.
set -e
mkdir -p server
printf '\050\265\057\375 not really zstd' > server/data.bin
