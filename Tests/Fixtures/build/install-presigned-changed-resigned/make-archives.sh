# A program signed ad hoc with the entitlements the app is given, then patched after it
# was signed: a byte of each architecture's code flipped, so its signature no longer
# matches. A build that left it as it is would leave an app that fails to verify.
cp /bin/echo tool
cat > entitlements.plist <<'X'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.cs.allow-jit</key>
	<true/>
</dict>
</plist>
X
codesign --force --sign - --identifier com.example.fixture.presigned --entitlements entitlements.plist tool
# Every slice: a byte a page into each architecture's code flipped (its offset from the
# universal file's table: 8 + 20 * index + 8).
count=$(od -An -tu1 -j7 -N1 tool | tr -d ' ')
index=0
while [ "$index" -lt "$count" ]; do
  at=$((8 + 20 * index + 8))
  offset=$(od -An -tu1 -j$at -N4 tool | awk 'NF {print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4}')
  byte=$(od -An -tu1 -j$((offset + 4096)) -N1 tool | tr -d ' ')
  printf "\\$(printf %o $(( (byte + 1) % 256 )))" | dd of=tool bs=1 seek=$((offset + 4096)) conv=notrunc 2>/dev/null
  index=$((index + 1))
done
if codesign --verify --strict tool 2>/dev/null; then
  echo "the changed tool still verifies" >&2
  exit 1
fi
