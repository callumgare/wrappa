#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift server
printf 'hi\n' > src/Drift/readme.txt
cd src && bsdtar -czf ../server/game.tar.gz Drift
