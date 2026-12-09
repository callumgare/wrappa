import Foundation
import Testing

@testable import WrappaCoreInstructions

/// @see docs/wrappfile/instructions.md § "EDIT"
@Suite struct IniEditorTests {
  func edit(_ text: String, _ options: [String], keysMustExist: Bool = false) throws -> String {
    let settings = options.map { IniSetting($0)! }
    let edited = try IniEditor.edit(
      Array(text.utf8), settings: settings, keysMustExist: keysMustExist)
    return String(decoding: edited, as: UTF8.self)
  }

  @Test func anOptionIsSplitAtTheFirstDotAndTheFirstEqualsAfterIt() {
    let setting = IniSetting("Server.Url=http://a.example/b.c?d=e")
    #expect(setting == IniSetting(section: "Server", key: "Url", value: "http://a.example/b.c?d=e"))
    #expect(IniSetting(".language=en") == IniSetting(section: "", key: "language", value: "en"))
    #expect(IniSetting("Video.Width=") == IniSetting(section: "Video", key: "Width", value: ""))
  }

  @Test(arguments: ["Width=1280", "Video.Width", "Video.=1"])
  func anOptionWithoutASectionKeyAndValueIsNone(option: String) {
    #expect(IniSetting(option) == nil)
  }

  @Test func aLastLineWithNoEndingGetsOneBeforeWhatsAdded() throws {
    #expect(try edit("[Video]\nWidth=640", ["Video.Depth=32"]) == "[Video]\nWidth=640\nDepth=32\n")
    #expect(
      try edit("[Video]\nWidth=640", ["Audio.Volume=5"])
        == "[Video]\nWidth=640\n[Audio]\nVolume=5\n")
  }

  @Test func aChangedLineKeepsItsIndentAndItsKeysSpelling() throws {
    #expect(
      try edit("[Video]\n  wIdth = 640 \n", ["Video.Width=1280"]) == "[Video]\n  wIdth=1280\n")
  }

  @Test func aMissingSettingGoesBeforeTheBlankLinesAndCommentsEndingItsSection() throws {
    #expect(
      try edit("[A]\nx=1\n\n; next\n[B]\ny=2\n", ["A.z=3"]) == "[A]\nx=1\nz=3\n\n; next\n[B]\ny=2\n"
    )
  }

  @Test func aSettingInASectionWithNoneGoesAfterItsHeader() throws {
    #expect(
      try edit("[A]\n; only a comment\n[B]\n", ["A.x=1"]) == "[A]\nx=1\n; only a comment\n[B]\n")
  }

  @Test func aKeyAboveEverySectionWithNoneThereGoesAfterWhatsThere() throws {
    #expect(try edit("; Drift\n\n[A]\nx=1\n", [".k=v"]) == "; Drift\nk=v\n\n[A]\nx=1\n")
    #expect(try edit("[A]\nx=1\n", [".k=v"]) == "k=v\n[A]\nx=1\n")
    #expect(try edit("", [".k=v", "A.x=1"]) == "k=v\n[A]\nx=1\n")
  }

  @Test func twoSettingsOfOneMissingSectionAddItOnce() throws {
    #expect(try edit("[A]\n", ["B.x=1", "b.y=2"]) == "[A]\n[B]\nx=1\ny=2\n")
  }

  @Test func aSettingGivenTwiceIsWrittenAsTheLastGivesIt() throws {
    #expect(try edit("[A]\n", ["A.x=1", "A.x=2"]) == "[A]\nx=2\n")
  }

  @Test func aCommentedOutSettingAndALineWithNoEqualsNeverMatch() throws {
    #expect(
      try edit("[A]\ny=1\n;x=1\n# x=1\nx\n", ["A.x=2"]) == "[A]\ny=1\nx=2\n;x=1\n# x=1\nx\n")
  }

  @Test func sectionsAndKeysAreMatchedIgnoringCaseBeyondASCIIInUTF8() throws {
    #expect(try edit("[Réglages]\nÉcran=1\n", ["RÉGLAGES.écran=2"]) == "[Réglages]\nÉcran=2\n")
  }

  @Test func aUTF8ByteOrderMarkIsKept() throws {
    let marked = [0xEF, 0xBB, 0xBF] + Array("[A]\r\nx=1\r\n".utf8)
    let edited = try IniEditor.edit(
      marked, settings: [IniSetting("A.x=é")!, IniSetting("A.y=2")!], keysMustExist: false)
    #expect(edited == [0xEF, 0xBB, 0xBF] + Array("[A]\r\nx=é\r\ny=2\r\n".utf8))
  }

  @Test func theFirstLineEndingDecidesWhatsAdded() throws {
    #expect(try edit("[A]\r\nx=1\n", ["A.y=2"]) == "[A]\r\nx=1\ny=2\r\n")
  }

  @Test func eachLineKeepsItsOwnEnding() throws {
    #expect(try edit("[A]\nx=1\r\ny=1\n", ["A.x=2"]) == "[A]\nx=2\r\ny=1\n")
  }

  @Test func keysMustExistNamesEachThatIsnt() throws {
    #expect(throws: (any Error).self) {
      try edit("[A]\nx=1\n", ["A.x=2", "A.y=1", "B.z=1"], keysMustExist: true)
    }
    do {
      _ = try edit("[A]\nx=1\n", ["A.x=2", "A.y=1", "B.z=1"], keysMustExist: true)
    } catch {
      #expect("\(error)".contains("A.y, B.z"))
    }
    #expect(try edit("[A]\nX=1\n", ["a.x=2"], keysMustExist: true) == "[A]\nX=2\n")
  }

  @Test func theEncodingIsTheMarkOrValidUTF8OrBytes() {
    #expect(IniEditor.Encoding.of([0xFF, 0xFE, 0x41, 0x00]) == .utf16LittleEndian)
    #expect(IniEditor.Encoding.of([0xFE, 0xFF, 0x00, 0x41]) == .utf16BigEndian)
    #expect(IniEditor.Encoding.of([0xEF, 0xBB, 0xBF, 0x41]) == .utf8(mark: true))
    #expect(IniEditor.Encoding.of(Array("é".utf8)) == .utf8(mark: false))
    #expect(IniEditor.Encoding.of([0x43, 0x61, 0x66, 0xE9]) == .bytes)
  }

  @Test func aFileInAnotherEncodingMatchesASCIICaseOnly() throws {
    // [Café] in Windows-1252, then a key: the section's é (0xE9) isn't matched by É.
    let file: [UInt8] = Array("[Caf".utf8) + [0xE9] + Array("]\nX=1\n".utf8)
    let settings = [IniSetting("CAF\u{E9}.x=2")!]
    #expect(throws: (any Error).self) {
      // Not matched, so the section would be added, and its name isn't ASCII.
      try IniEditor.edit(file, settings: settings, keysMustExist: false)
    }
  }

  @Test func aNonASCIIValueFailsForAFileInAnotherEncoding() {
    let file: [UInt8] = [0x3B, 0xE9, 0x0A] + Array("[A]\nx=1\n".utf8)
    #expect(throws: (any Error).self) {
      try IniEditor.edit(file, settings: [IniSetting("A.x=é")!], keysMustExist: false)
    }
  }

  @Test func utf16IsKeptInItsByteOrder() throws {
    var little: [UInt8] = [0xFF, 0xFE]
    for unit in "[A]\nx=1\n".utf16 { little += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
    let edited = try IniEditor.edit(
      little, settings: [IniSetting("a.X=é")!], keysMustExist: false)
    var expected: [UInt8] = [0xFF, 0xFE]
    for unit in "[A]\nx=é\n".utf16 { expected += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
    #expect(edited == expected)
  }
}

/// @see docs/wrappfile/instructions.md § "EDIT"
@Suite struct PlistEditorTests {
  func xml(_ dictionary: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
  }

  func edit(_ dictionary: [String: Any], _ options: [String]) throws -> [String: Any] {
    let data = try PlistEditor.edit(
      try xml(dictionary), settings: options.map { PlistSetting($0)! })
    return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
  }

  @Test func theKeyIsSplitAtItsLastColonOnlyWhenATypeFollows() {
    #expect(PlistSetting("ns:Lap:int=4") == PlistSetting(key: "ns:Lap", type: .int, value: "4"))
    #expect(PlistSetting("ns:Note=a=b") == PlistSetting(key: "ns:Note", type: nil, value: "a=b"))
    #expect(PlistSetting("Fast:bool=true") == PlistSetting(key: "Fast", type: .bool, value: "true"))
    #expect(PlistSetting("NoValue") == nil)
  }

  @Test func aNewKeyIsAStringWithoutAType() throws {
    let edited = try edit([:], ["Plain=7", "Fast:bool=true", "Zoom:real=2"])
    #expect(PlistEditor.type(of: edited["Plain"]!) == .string)
    #expect(PlistEditor.type(of: edited["Fast"]!) == .bool)
    #expect(PlistEditor.type(of: edited["Zoom"]!) == .real)
  }

  @Test(arguments: ["Laps=1.0", "Laps=1e2", "Laps=x", "Laps=", "Fast=yes", "Fast=TRUE", "Fast=1"])
  func aValueThatIsntItsKeysTypeFails(option: String) throws {
    #expect(throws: (any Error).self) {
      try edit(["Laps": 3, "Fast": false], [option])
    }
  }

  @Test(arguments: ["Gears:int=1.0", "Zoom:real=1.", "Zoom:real=nan", "Zoom:real=inf"])
  func aNewKeysValueIsReadStrictly(option: String) {
    #expect(throws: (any Error).self) { try edit([:], [option]) }
  }

  @Test func aRealTakesAnInteger() throws {
    let edited = try edit(["Scale": 0.5], ["Scale=2", "New:real=-3"])
    #expect(PlistEditor.type(of: edited["Scale"]!) == .real)
    #expect(edited["Scale"] as? Double == 2)
    #expect(edited["New"] as? Double == -3)
  }

  @Test func anExistingKeysTypeIsKept() throws {
    let edited = try edit(["Name": "Drift", "Laps": 3], ["Name=42", "Laps:int=-7"])
    #expect(edited["Name"] as? String == "42")
    #expect(PlistEditor.type(of: edited["Laps"]!) == .int)
  }

  @Test(arguments: ["Laps:string=7", "Laps:real=7", "Name:bool=true"])
  func aTypeThatIsntTheKeysFails(option: String) {
    #expect(throws: (any Error).self) { try edit(["Laps": 3, "Name": "x"], [option]) }
  }

  @Test func aKeyOfAnotherTypeCantBeSet() {
    for value: Any in [["a"], ["k": "v"], Date(), Data([1])] {
      #expect(throws: (any Error).self) { try edit(["Other": value], ["Other=x"]) }
    }
  }

  @Test func aTopLevelThatIsntADictionaryFails() throws {
    let array = try PropertyListSerialization.data(
      fromPropertyList: ["a"], format: .xml, options: 0)
    #expect(throws: (any Error).self) {
      try PlistEditor.edit(array, settings: [PlistSetting("a=b")!])
    }
  }

  @Test func theFormatIsKept() throws {
    let binary = try PropertyListSerialization.data(
      fromPropertyList: ["Laps": 3], format: .binary, options: 0)
    let edited = try PlistEditor.edit(binary, settings: [PlistSetting("Laps=4")!])
    #expect(edited.starts(with: Array("bplist00".utf8)))
    let fromXML = try PlistEditor.edit(try xml(["Laps": 3]), settings: [PlistSetting("Laps=4")!])
    #expect(fromXML.starts(with: Array("<?xml".utf8)))
  }

  @Test func anEmptyOneIsAnXMLDictionary() throws {
    var format = PropertyListSerialization.PropertyListFormat.binary
    let read = try PropertyListSerialization.propertyList(from: PlistEditor.empty, format: &format)
    #expect(format == .xml)
    #expect((read as? [String: Any])?.isEmpty == true)
  }
}

/// @see docs/wrappfile/instructions.md § "EDIT"
@Suite struct GlobTests {
  @Test(arguments: [
    ("*.ini", "a.ini", true), ("*.ini", "a.INI", false), ("*.ini", ".hidden.ini", false),
    (".*.ini", ".hidden.ini", true), ("slot?.sav", "slot1.sav", true),
    ("slot?.sav", "slot10.sav", false), ("*a*b", "xaab", true), ("*a*b", "xaba", false),
    ("*", "anything", true), ("a?", "a", false),
  ])
  func matchesStarAndQuestionMark(pattern: String, name: String, matches: Bool) {
    #expect(Glob.matches(pattern, name) == matches)
  }

  @Test func aGlobHasAStarOrQuestionMarkInItsLastPart() {
    #expect(Edit.isGlob("Resources/game/*.cfg"))
    #expect(Edit.isGlob("slot?.sav"))
    #expect(!Edit.isGlob("Resources/ga*me/drift.ini"))
    #expect(!Edit.isGlob("Resources/game/"))
  }
}
