#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
# A tar compressed with gzip, named as zstd's: the module's unpacker is chosen by its name.
set -e
mkdir -p src/Drift
printf 'hi\n' > src/Drift/readme.txt
cd src && tar -cf - Drift | gzip > ../data.tar.zst
