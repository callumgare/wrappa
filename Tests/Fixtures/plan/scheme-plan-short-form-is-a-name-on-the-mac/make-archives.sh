#!/bin/sh
# Run by the fixture runner in the case's copy, before planning, with PATH=/usr/bin:/bin:/usr/sbin.
# A file of the Mac's whose name looks like a Windows path.
set -e
printf 'a file named like a Windows path\n' > 'C:\x.txt'
