#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'PAK1 inner\n' > src/Drift/inner.bin
cd src && bsdtar -czf ../outer.tar.gz Drift
