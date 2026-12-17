/// How long a test gives a handler to answer `hello`: three minutes, not wrappa's one.
/// A new program's first run waits while macOS checks it, and a full run starts hundreds
/// at once, more with two runs on one Mac, so a handler can take over a minute to start.
/// A case about `hello`'s limit sets its own (`hello-time-limit`).
public let testHelloTimeLimit: Duration = .seconds(180)

/// `testHelloTimeLimit` in whole seconds, as a launcher's `WRAPPA_TEST_HELLO_LIMIT` reads it.
public let testHelloTimeLimitSeconds = "180"
