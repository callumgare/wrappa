import Foundation
import Testing
import WrappaExtensionKit

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaCoreInstructions

/// The message of the refusal a body throws, or nil when it throws none, or another error.
func refusal(_ body: () throws -> Any) -> String? {
  do {
    _ = try body()
    return nil
  } catch let refusal as Refusal {
    return refusal.message
  } catch {
    return "not a refusal: \(error)"
  }
}

/// @see docs/wrapp/instructions/edit.md § "EDIT"
@Suite struct IniEditorTests {
  func editBytes(_ data: [UInt8], _ options: [String]) throws -> [UInt8] {
    try IniEditor.edit(data, settings: options.map { IniSetting($0)! }, keysMustExist: false)
  }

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
    let message = refusal {
      try edit("[A]\nx=1\n", ["A.x=2", "A.y=1", "B.z=1"], keysMustExist: true)
    }
    #expect(message == "--keys-must-exist: A.y, B.z aren't in the file")
    #expect(try edit("[A]\nX=1\n", ["a.x=2"], keysMustExist: true) == "[A]\nX=2\n")
  }

  @Test func theEncodingIsTheMarkOrValidUTF8OrBytes() throws {
    #expect(try IniEditor.Encoding.of([0xFF, 0xFE, 0x41, 0x00]) == .utf16LittleEndian)
    #expect(try IniEditor.Encoding.of([0xFE, 0xFF, 0x00, 0x41]) == .utf16BigEndian)
    #expect(try IniEditor.Encoding.of([0xEF, 0xBB, 0xBF, 0x41]) == .utf8(mark: true))
    #expect(try IniEditor.Encoding.of(Array("é".utf8)) == .utf8(mark: false))
    #expect(try IniEditor.Encoding.of([0x43, 0x61, 0x66, 0xE9]) == .bytes(mark: false))
    #expect(try IniEditor.Encoding.of([0xEF, 0xBB, 0xBF, 0xE9]) == .bytes(mark: true))
  }

  @Test func textItCantEditIsRefused() {
    #expect(
      refusal { try IniEditor.Encoding.of([0xFF, 0xFE, 0x00, 0x00, 0x41, 0, 0, 0]) }?
        .contains("UTF-32") == true)
    #expect(
      refusal { try IniEditor.Encoding.of([0x00, 0x00, 0xFE, 0xFF]) }?
        .contains("UTF-32") == true)
    #expect(
      refusal { try IniEditor.Encoding.of([0xFF, 0xFE, 0x41, 0x00, 0x42]) }?
        .contains("odd number of bytes") == true)
    #expect(
      refusal { try IniEditor.Encoding.of([0x5B, 0x00, 0x41, 0x00]) }?
        .contains("UTF-16 without a byte-order mark") == true)
  }

  @Test func aUTF8MarkOnAFileEditedByteForByteIsKept() throws {
    let file: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("[A]\nx=".utf8) + [0xE9, 0x0A]
    #expect(
      try editBytes(file, ["a.y=2"])
        == [0xEF, 0xBB, 0xBF] + Array("[A]\nx=".utf8) + [0xE9, 0x0A] + Array("y=2\n".utf8))
  }

  @Test func aHeaderEndsAtItsFirstBracketAndWhatFollowsIsIgnored() throws {
    #expect(
      try edit("[Audio]\nWidth=1\n  [Video] ; display\nWidth=640\n", ["Audio.Width=2"])
        == "[Audio]\nWidth=2\n  [Video] ; display\nWidth=640\n")
    #expect(try edit("[A]]\nx=1\n", ["A.x=2"]) == "[A]]\nx=2\n")
  }

  @Test func aLoneCarriageReturnEndsALine() throws {
    #expect(try edit("[A]\rx=1\r", ["A.x=2", "A.y=3"]) == "[A]\rx=2\ry=3\r")
    #expect(try edit("[A]\rx=1", ["B.y=3"]) == "[A]\rx=1\r[B]\ry=3\r")
    #expect(try edit("[A]\nx=1\r", ["A.x=2"]) == "[A]\nx=2\r")
  }

  @Test(arguments: ["A.x=1\n[B]", "A.x=1\r", "A.x\ny=1"])
  func aSettingHoldingALineBreakFails(option: String) {
    #expect(refusal { try edit("[A]\n", [option]) }?.contains("line break") == true)
  }

  @Test func aFileInAnotherEncodingMatchesASCIICaseOnly() throws {
    // [Café] in Windows-1252, then a key: the section's é (0xE9) isn't matched by É.
    let file: [UInt8] = Array("[Caf".utf8) + [0xE9] + Array("]\nX=1\n".utf8)
    let settings = [IniSetting("CAF\u{E9}.x=2")!]
    // Not matched, so the section would be added, and its name isn't ASCII.
    let message = refusal { try IniEditor.edit(file, settings: settings, keysMustExist: false) }
    #expect(message?.contains("the section or key isn't ASCII") == true)
  }

  @Test func aNonASCIIValueFailsForAFileInAnotherEncoding() {
    let file: [UInt8] = [0x3B, 0xE9, 0x0A] + Array("[A]\nx=1\n".utf8)
    let message = refusal {
      try IniEditor.edit(file, settings: [IniSetting("A.x=é")!], keysMustExist: false)
    }
    #expect(message?.contains("A.x=é: the value isn't ASCII") == true)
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

/// @see docs/wrapp/instructions/edit.md § "EDIT"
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

  @Test(arguments: [
    ("Laps=1.0", "Laps is an integer, which takes a whole number, not 1.0"),
    ("Laps=1e2", "Laps is an integer, which takes a whole number, not 1e2"),
    ("Laps=x", "Laps is an integer, which takes a whole number, not x"),
    ("Laps=", "Laps is an integer, which takes a whole number, not "),
    ("Laps=99999999999999999999", "Laps is an integer, which takes a whole number"),
    ("Fast=yes", "Fast is a boolean, which takes true or false, not yes"),
    ("Fast=TRUE", "Fast is a boolean, which takes true or false, not TRUE"),
    ("Fast=1", "Fast is a boolean, which takes true or false, not 1"),
  ])
  func aValueThatIsntItsKeysTypeFails(option: String, message: String) throws {
    #expect(refusal { try edit(["Laps": 3, "Fast": false], [option]) }?.hasPrefix(message) == true)
  }

  @Test(arguments: [
    ("Gears:int=1.0", "Gears is an integer"), ("Zoom:real=1.", "Zoom is a real"),
    ("Zoom:real=nan", "Zoom is a real"), ("Zoom:real=inf", "Zoom is a real"),
    ("Zoom:real=1e400", "Zoom: 1e400 isn't a number a real can store"),
    ("Zoom:real=1e-400", "Zoom: 1e-400 isn't a number a real can store"),
  ])
  func aNewKeysValueIsReadStrictly(option: String, message: String) {
    #expect(refusal { try edit([:], [option]) }?.hasPrefix(message) == true)
  }

  @Test func zeroWrittenAnyWayIsAReal() throws {
    #expect(try edit([:], ["Z:real=0.0e-400"])["Z"] as? Double == 0)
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
    #expect(refusal { try edit(["Laps": 3, "Name": "x"], [option]) }?.contains(", not a") == true)
  }

  @Test func aKeyOfAnotherTypeCantBeSet() {
    for value: Any in [["a"], ["k": "v"], Date(), Data([1])] {
      #expect(
        refusal { try edit(["Other": value], ["Other=x"]) }?.contains("which --plist can't set")
          == true)
    }
  }

  @Test func aTopLevelThatIsntADictionaryFails() throws {
    let array = try PropertyListSerialization.data(
      fromPropertyList: ["a"], format: .xml, options: 0)
    let message = refusal { try PlistEditor.edit(array, settings: [PlistSetting("a=b")!]) }
    #expect(message == "its top level isn't a dictionary, so it has no keys to set")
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

/// @see docs/wrapp/instructions/edit.md § "EDIT"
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

/// A launch's `EDIT` of a file in a store, and how any `EDIT` writes its file.
@Suite struct EditAtLaunchTests {
  /// A store's folder on disk: `<store>/contents/`, `store.json` beside it.
  func store() throws -> (store: URL, contents: URL) {
    let store = testTemporaryDirectory.appending(
      path: "wrappa-edit-\(UUID())", directoryHint: .isDirectory)
    let contents = store.appending(path: "contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: store.appending(path: "store.json"))
    return (store, contents)
  }

  /// @see docs/wrapp/paths.md § "`store://`" - `store://saves` is the store's folder: the `contents/` of its folder on disk, never its lock or `store.json`
  @Test(arguments: ["../x.ini", "a/../../x.ini", "../store.json"])
  func aPathThatLeavesTheStoresFolderIsRefused(path: String) throws {
    let (store, contents) = try store()
    defer { try? FileManager.default.removeItem(at: store) }
    let message = refusal {
      try Edit.editAtLaunch(
        path, in: contents, ini: ["A.b=1"], plist: [], keysMustExist: false, create: true)
    }
    #expect(message?.contains("leaves its store's folder") == true)
    #expect(!FileManager.default.fileExists(atPath: store.appending(path: "x.ini").path))
    #expect(try String(contentsOf: store.appending(path: "store.json"), encoding: .utf8) == "{}")
  }

  /// @see docs/wrapp/paths.md § "`store://`" - `store://saves` is the store's folder: the `contents/` of its folder on disk, never its lock or `store.json`
  @Test func aLinkOutOfTheStoresFolderIsNotWrittenThrough() throws {
    let (store, contents) = try store()
    defer { try? FileManager.default.removeItem(at: store) }
    try FileManager.default.createSymbolicLink(
      at: contents.appending(path: "up"), withDestinationURL: store)
    let message = refusal {
      try Edit.editAtLaunch(
        "up/x.ini", in: contents, ini: ["A.b=1"], plist: [], keysMustExist: false, create: true)
    }
    #expect(message != nil)
    #expect(!FileManager.default.fileExists(atPath: store.appending(path: "x.ini").path))
  }

  @Test func aPathWithDotsThatStaysInsideIsEdited() throws {
    let (store, contents) = try store()
    defer { try? FileManager.default.removeItem(at: store) }
    try Edit.editAtLaunch(
      "a/../x.ini", in: contents, ini: ["A.b=1"], plist: [], keysMustExist: false, create: true)
    #expect(
      try String(contentsOf: contents.appending(path: "x.ini"), encoding: .utf8) == "[A]\nb=1\n")
  }

  @Test func anEditedFileIsReplacedWholeAndKeepsItsMode() throws {
    let (store, contents) = try store()
    defer { try? FileManager.default.removeItem(at: store) }
    let file = contents.appending(path: "x.ini")
    try Data("[A]\nb=0\n".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
    let before = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber]
    try Edit.editAtLaunch(
      "x.ini", in: contents, ini: ["A.b=1"], plist: [], keysMustExist: false, create: false)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(try String(contentsOf: file, encoding: .utf8) == "[A]\nb=1\n")
    #expect(attributes[.posixPermissions] as? Int == 0o444)
    // Renamed over it: a new file, not the old one written in place.
    #expect(attributes[.systemFileNumber] as? Int != before as? Int)
    #expect(try FileManager.default.contentsOfDirectory(atPath: contents.path) == ["x.ini"])
  }

  @Test func aFileWithOtherHardLinksIsWrittenInPlace() throws {
    let (store, contents) = try store()
    defer { try? FileManager.default.removeItem(at: store) }
    let file = contents.appending(path: "x.ini")
    let other = contents.appending(path: "y.ini")
    try Data("[A]\nb=0\n".utf8).write(to: file)
    try FileManager.default.linkItem(at: file, to: other)
    try Edit.editAtLaunch(
      "x.ini", in: contents, ini: ["A.b=1"], plist: [], keysMustExist: false, create: false)
    #expect(try String(contentsOf: other, encoding: .utf8) == "[A]\nb=1\n")
  }
}
