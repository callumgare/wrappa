import Testing

@testable import WrappaExtensionKit

/// @see docs/isolation.md § "How a URL is resolved"
@Suite struct RequestURLTests {
  @Test func resolvesCaseDefaultPortsDotsAndPercentEncoding() throws {
    let url = try #require(RequestURL("HTTPS://Example.COM:443/a/./b/../c/%6Eotes.txt?x=1#y"))
    #expect(url.scheme == "https")
    #expect(url.host == "example.com")
    #expect(url.port == nil)
    #expect(url.segments == ["a", "c", "notes.txt"])
  }

  @Test func keepsAPortThatIsntTheDefault() throws {
    #expect(try #require(RequestURL("http://example.com:8080/a")).port == 8080)
    #expect(try #require(RequestURL("http://example.com:80/a")).port == nil)
  }

  @Test func onlyHTTPAndHTTPS() {
    #expect(RequestURL("ftp://example.com/a") == nil)
    #expect(RequestURL("/a/b") == nil)
  }

  @Test func beneathIsSegmentBySegment() throws {
    let base = try #require(RequestURL("https://example.com/a/b/"))
    #expect(try #require(RequestURL("https://example.com/a/b")).isAtOrBeneath(base))
    #expect(try #require(RequestURL("https://example.com/a/b/c/../d")).isAtOrBeneath(base))
    #expect(!(try #require(RequestURL("https://example.com/a/b1/x")).isAtOrBeneath(base)))
    #expect(!(try #require(RequestURL("https://example.com/a/b/../c")).isAtOrBeneath(base)))
    #expect(!(try #require(RequestURL("http://example.com/a/b/x")).isAtOrBeneath(base)))
    #expect(!(try #require(RequestURL("https://example.com:8443/a/b/x")).isAtOrBeneath(base)))
  }

  /// An encoded `/` or dot segment is never beneath an allowed URL.
  @Test func anEncodedSlashOrDotSegmentIsNeverBeneath() throws {
    let base = try #require(RequestURL("https://example.com/a/"))
    for url in [
      "https://example.com/a/..%2Fsecret", "https://example.com/a/%2e%2e/secret",
      "https://example.com/a/%2E/b", "https://example.com/a/x%2fy",
    ] {
      #expect(!(try #require(RequestURL(url)).isAtOrBeneath(base)), "\(url)")
    }
    #expect(try #require(RequestURL("https://example.com/a/%62")).isAtOrBeneath(base))
  }

  /// @see docs/wrapp/instructions/add.md § "ADD" - a download's name is its URL's last
  /// segment, percent-decoded; one ending in `/` has none.
  @Test func aDownloadsName() {
    #expect(RequestURL.name(of: "https://example.com/dl/drift%20v2.zip") == "drift v2.zip")
    #expect(RequestURL.name(of: "https://example.com/dl/x.zip?mirror=1") == "x.zip")
    #expect(RequestURL.name(of: "https://example.com/latest/") == nil)
    #expect(RequestURL.name(of: "https://example.com") == nil)
  }
}

/// @see docs/isolation.md § "Allowed requests"
@Suite struct AllowedRequestTests {
  @Test func aURLAllowsItselfAndWhatsBeneathIt() {
    let access = Access(requests: ["https://example.com/downloads/"])
    #expect(access.allowsRequest("https://example.com/downloads/a.zip"))
    #expect(access.allowsRequest("https://EXAMPLE.com/downloads/sub/../b.zip"))
    #expect(!access.allowsRequest("https://example.com/downloads2/a.zip"))
    #expect(!access.allowsRequest("https://example.org/downloads/a.zip"))
  }

  @Test func aHostAloneAllowsEveryHTTPAndHTTPSURLOnItOnAnyPort() {
    let access = Access(requests: ["Example.com"])
    #expect(access.allowsRequest("https://example.com/a"))
    #expect(access.allowsRequest("http://example.com:8080/b"))
    #expect(!access.allowsRequest("https://sub.example.com/a"))
    #expect(!access.allowsRequest("ftp://example.com/a"))
  }

  @Test func aStarAllowsAny() {
    #expect(Access(requests: ["*"]).allowsRequest("https://anything.example/x"))
  }

  @Test func noneIsAllowedUnlessGiven() {
    #expect(!Access().allowsRequest("https://example.com/a"))
  }
}
