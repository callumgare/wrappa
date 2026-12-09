import Testing

@testable import WrappaPlanner

/// @see docs/wrappfile/states-and-signals.md § "A trigger's data" - each trigger carries a
/// MATCHES's named groups
@Suite struct RegexGroupsTests {
  @Test func eachNamedGroupOnceInOrder() {
    #expect(
      RegexGroups.names(in: #"(?<done>\d+) of (?<total>\d+)(?<done>x)"#) == ["done", "total"])
  }

  @Test func whatOnlyLooksLikeOneIsnt() {
    #expect(RegexGroups.names(in: #"(?<=a)(?<!b)\(?<escaped>x\)"#).isEmpty)
    #expect(RegexGroups.names(in: #"[(?<inSet>x]\Q(?<quoted>\E(?<real>y)"#) == ["real"])
    #expect(RegexGroups.names(in: #"\\(?<afterEscapedSlash>z)"#) == ["afterEscapedSlash"])
  }
}
