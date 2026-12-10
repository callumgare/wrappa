# A program already signed ad hoc, under an identifier of its own, which a build that
# signed it again would replace, and the same bytes as the app must hold if it doesn't.
cp /bin/echo tool
codesign --force --sign - --identifier com.example.fixture.presigned tool
mkdir -p expected-files/Resources/bin
cp tool expected-files/Resources/bin/tool
