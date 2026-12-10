#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p src/Drift
printf 'inner contents\n' > src/Drift/inner.pak
cd src && bsdtar -czf ../outer.tar.gz Drift
