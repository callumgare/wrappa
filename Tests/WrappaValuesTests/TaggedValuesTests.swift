import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaValues

private let at = PlanLocation(file: "Wrappfile", line: 1, column: 1)

private func evaluate(_ tagged: JSONValue, _ reads: [String: JSONValue] = [:]) throws
  -> JSONValue
{
  try TaggedValues.evaluate(tagged, at: at) { reads[$0] }
}

/// @see docs/execution-model.md § "When a value is known" - a value known only when reached
/// is worked out when it's reached, with the operators planning uses
@Suite struct TaggedValuesTests {
  @Test func operatorsWorkAsPlanningsDo() throws {
    let percent: JSONValue = [
      "op": "/",
      "args": [
        ["op": "*", "args": [["read": "signal.copying.done"], ["value": 100]]],
        ["read": "signal.copying.total"],
      ],
    ]
    #expect(
      try evaluate(percent, ["signal.copying.done": 1, "signal.copying.total": 4]) == 25)
    #expect(try evaluate(["op": "NOT", "args": [["value": false]]]) == true)
    #expect(try evaluate(["op": "-", "args": [["value": 3]]]) == -3)
    #expect(try evaluate(["op": ">", "args": [["read": "x"], ["value": 1]]], ["x": 2]) == true)
  }

  /// @see docs/building/planning.md § "Its schema" - the expression table
  @Test func textIndexesListsAndObjectsAreWorkedOut() throws {
    let text: JSONValue = ["text": ["exited ", ["read": "signal.ended.code"]]]
    #expect(try evaluate(text, ["signal.ended.code": 3]) == "exited 3")
    let index: JSONValue = ["index": ["read": "state.list"], "key": ["value": 1]]
    #expect(try evaluate(index, ["state.list": ["a", "b"]]) == "b")
    let list: JSONValue = ["list": [["read": "platform.arch"], ["value": 1]]]
    #expect(try evaluate(list, ["platform.arch": "arm64"]) == ["arm64", 1])
    let object: JSONValue = ["object": ["arch": ["read": "platform.arch"], "n": ["value": 2]]]
    #expect(try evaluate(object, ["platform.arch": "x86_64"]) == ["arch": "x86_64", "n": 2])
  }

  @Test func aReadsFieldsIndexItsValue() throws {
    #expect(try evaluate(["read": "state.settings.mode"], ["state.settings": ["mode": "a"]]) == "a")
    #expect(try evaluate(["read": "m::state.s.k"], ["m::state.s": ["k": 1]]) == 1)
    #expect(TaggedValues.split("m::n::state.s.k.l") == ("m::n::state.s", ["k", "l"]))
    #expect {
      try evaluate(["read": "state.settings.other"], ["state.settings": ["mode": "a"]])
    } throws: { error in
      (error as? ValueProblem)?.check == "missing-key"
    }
  }

  @Test func aReadWithNoValueIsAProblemWhereItIs() {
    #expect {
      try evaluate(["read": "signal.missing"])
    } throws: { error in
      (error as? ValueProblem)?.check == "known-when-reached" && (error as? ValueProblem)?.at == at
    }
  }

  @Test func aWrongOperandIsTheProblemPlanningGives() {
    #expect {
      try evaluate(["op": "+", "args": [["value": 1], ["value": "a"]]])
    } throws: { error in
      (error as? ValueProblem)?.check == "wrong-operand"
    }
  }

  @Test func somethingThatIsntAnExpressionIsAProblem() {
    #expect(throws: ValueProblem.self) { try evaluate(["nothing": true]) }
  }
}

/// @see docs/wrappfile/types.md § "A value in a word"
@Suite struct ValueTextTests {
  @Test func scalarsAreWrittenAsJSONWritesThem() throws {
    #expect(try ValueText.text(of: 4, at: at) == "4")
    #expect(try ValueText.text(of: 3.5, at: at) == "3.5")
    #expect(try ValueText.text(of: false, at: at) == "false")
    #expect(try ValueText.text(of: .null, at: at) == "null")
  }

  @Test func aListOrObjectHasNoText() {
    #expect(throws: ValueProblem.self) { try ValueText.text(of: [1], at: at) }
    #expect(throws: ValueProblem.self) { try ValueText.text(of: ["a": 1], at: at) }
  }
}

/// @see docs/wrappfile/value-expressions.md § "The Mac"
@Suite struct HostMacTests {
  /// The Mac's own architecture, not the process's: an Apple silicon Mac says it has
  /// arm64 even to a process under Rosetta, and a translated process is on one.
  @Test func theArchitectureIsTheMacsNotTheProcesss() {
    #expect(HostMac.arch(hasARM64: true, translated: false) == "arm64")
    #expect(HostMac.arch(hasARM64: true, translated: true) == "arm64")
    #expect(HostMac.arch(hasARM64: nil, translated: true) == "arm64")
    #expect(HostMac.arch(hasARM64: false, translated: nil) == "x86_64")
    #expect(HostMac.arch(hasARM64: nil, translated: nil) == "x86_64")
  }

  /// This Mac, read as the kernel says, whatever this test process was built for.
  @Test func thisMacIsReadFromTheKernel() {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    let arm = sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    #expect(HostMac.arch == (arm ? "arm64" : "x86_64"))
  }

  @Test func macOSIsItsMajorAndMinor() {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    #expect(HostMac.macos == "\(version.majorVersion).\(version.minorVersion)")
  }
}
