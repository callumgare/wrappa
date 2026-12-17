import AppKit
import WineHostProtocol

// Typing through an input method: the driver hands the host each key while the program has
// an IME open (`ime_key`), and the host's text input client gives it to the input method,
// recording what it composed or committed (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Input methods").
extension WineHostedView: @MainActor NSTextInputClient {
  /// Hands one key to the input method, as the plain driver drives its own: the key-down
  /// event made from a CGEvent, given to the input context; what the input method called
  /// back, in order, and whether it took the key (not if it asked for a command).
  func handleIME(_ key: wmh_ime_key) -> wmh_reply_ime_key {
    var reply = wmh_reply_ime_key()
    reply.window = programWindow?.windowID ?? 0
    guard let context = inputContext,
      let made = CGEvent(
        keyboardEventSource: nil, virtualKey: CGKeyCode(key.keycode), keyDown: true)
    else { return reply }
    made.flags = CGEventFlags(rawValue: UInt64(key.modifiers))
    made.setIntegerValueField(.keyboardEventAutorepeat, value: key.repeat != 0 ? 1 : 0)
    guard let event = NSEvent(cgEvent: made) else { return reply }
    imeRecord = IMERecord()
    let handled = context.handleEvent(event)
    let record = imeRecord ?? IMERecord()
    imeRecord = nil
    reply.handled = handled && !record.commanded ? 1 : 0
    let texts = record.texts.prefix(Int(WMH_IME_TEXTS_MAX))
    reply.count = UInt32(texts.count)
    withUnsafeMutableBytes(of: &reply.texts) { bytes in
      let slots = bytes.bindMemory(to: wmh_ime_text.self)
      for (index, text) in texts.enumerated() {
        slots[index] = Self.imeText(text.complete, text.text, text.selection)
      }
    }
    return reply
  }

  static func imeText(_ complete: Bool, _ text: String, _ selection: NSRange) -> wmh_ime_text {
    var slot = wmh_ime_text()
    let units = Array(text.utf16.prefix(Int(WMH_IME_TEXT_MAX)))
    slot.complete = complete ? 1 : 0
    slot.cursor_begin = UInt32(min(selection.location, units.count))
    slot.cursor_end = UInt32(min(selection.location + selection.length, units.count))
    slot.length = UInt32(units.count)
    withUnsafeMutableBytes(of: &slot.text) { bytes in
      let buffer = bytes.bindMemory(to: UInt16.self)
      for (index, unit) in units.enumerated() { buffer[index] = unit }
    }
    return slot
  }

  /// The program closed its IME: the marked text discarded, nothing sent.
  func clearIME() {
    markedText = NSMutableAttributedString()
    inputContext?.discardMarkedText()
  }

  // MARK: NSTextInputClient

  public func insertText(_ string: Any, replacementRange: NSRange) {
    let text = Self.plain(string)
    markedText = NSMutableAttributedString()
    imeRecord?.texts.append((true, text, NSRange(location: text.utf16.count, length: 0)))
  }

  public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    let text = Self.plain(string)
    markedText = NSMutableAttributedString(string: text)
    markedSelection = selectedRange
    imeRecord?.texts.append((false, text, selectedRange))
  }

  public func unmarkText() {
    markedText = NSMutableAttributedString()
    imeRecord?.texts.append((true, "", NSRange(location: 0, length: 0)))
  }

  override public func doCommand(by selector: Selector) {
    imeRecord?.commanded = true
  }

  public func selectedRange() -> NSRange { markedSelection }

  public func markedRange() -> NSRange {
    markedText.length > 0
      ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
  }

  public func hasMarkedText() -> Bool { markedText.length > 0 }

  public func attributedSubstring(
    forProposedRange range: NSRange, actualRange: NSRangePointer?
  ) -> NSAttributedString? {
    let whole = NSRange(location: 0, length: markedText.length)
    let part = NSIntersectionRange(range, whole)
    actualRange?.pointee = part
    return part.length > 0 ? markedText.attributedSubstring(from: part) : nil
  }

  public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

  /// Where the program shows its composition (`ime_rect`), mapped as the window's picture
  /// is, in Cocoa's screen coordinates: the candidate window goes below it.
  public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
    guard let window = programWindow, let rect = window.host?.imeRect(of: window.connection)
    else { return .zero }
    let local = CGPoint(x: rect.x - window.programFrame.x, y: rect.y - window.programFrame.y)
    let topLeft = viewPoint(local)
    let size = CGSize(width: rect.width * scale, height: rect.height * scale)
    let inView = NSRect(x: topLeft.x, y: topLeft.y, width: size.width, height: size.height)
    return window.convertToScreen(convert(inView, to: nil))
  }

  public func characterIndex(for point: NSPoint) -> Int { NSNotFound }

  static func plain(_ string: Any) -> String {
    (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
  }
}
