# A program already signed ad hoc, under an identifier of its own, which a build that
# signed it again would replace, and the same bytes as the app must hold if it doesn't.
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
mkdir -p expected-files/Resources/bin
cp tool expected-files/Resources/bin/tool
