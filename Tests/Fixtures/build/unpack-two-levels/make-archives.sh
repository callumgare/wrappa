#!/bin/sh
# Run by the fixture runner in the case's copy, before the build, with PATH=/usr/bin:/bin:/usr/sbin.
set -e
mkdir -p inner/data outer/Drift
printf 'level one\n' > inner/data/level1.txt
(cd inner && zip -q -r ../outer/Drift/data.zip data)
(cd outer && zip -q -r ../outer.zip Drift)
