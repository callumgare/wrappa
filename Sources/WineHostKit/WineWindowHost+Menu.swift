import AppKit
import WineHostProtocol

// The Window menu (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The Window menu") and files dragged onto a
// window (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a drag).
extension WineWindowHost {
  /// Gives the app's menu bar a Window menu with Minimize (⌘M), Zoom and Enter Full Screen
  /// (⌃⌘F), acting on the key window as its buttons do, so each is asked of the program.
  /// A menu bar with no Window menu gains one; one with it gains what it lacks.
  public func installWindowMenu() {
    let bar = NSApp.mainMenu ?? NSMenu(title: "Main")
    if NSApp.mainMenu == nil { NSApp.mainMenu = bar }
    let menu: NSMenu
    if let existing = bar.items.first(where: { $0.title == "Window" })?.submenu {
      menu = existing
    } else {
      menu = NSMenu(title: "Window")
      let item = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
      item.submenu = menu
      bar.addItem(item)
    }
    let wanted = [
      Self.menuItem("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", [.command]),
      Self.menuItem("Zoom", #selector(NSWindow.performZoom(_:)), "", []),
      Self.menuItem(
        "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ]
    for (index, item) in wanted.enumerated()
    where !menu.items.contains(where: { $0.action == item.action }) {
      menu.insertItem(item, at: min(index, menu.items.count))
    }
    NSApp.windowsMenu = menu
  }

  static func menuItem(
    _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    return item
  }

  // MARK: Dragging onto a window

  /// One step of a drag onto a window, waited on as the plain driver waits: entering
  /// 0.1 s then as an update, an update 3 s, leaving 0.1 s, the drop up to 180 s. The
  /// operation to show, or for a drop whether it was taken; none when the program didn't
  /// answer in time.
  func drag(
    _ type: UInt32, _ info: NSDraggingInfo?, onto window: WineProgramWindow
  ) -> NSDragOperation {
    var drag = wmh_drag()
    drag.type = type
    drag.window = window.windowID
    if let info {
      let local = window.hosted.programPoint(
        window.hosted.convert(info.draggingLocation, from: nil))
      drag.x = local.x
      drag.y = local.y
      drag.ops = UInt32(truncatingIfNeeded: info.draggingSourceOperationMask.rawValue)
      let name = info.draggingPasteboard.name.rawValue
      withUnsafeMutableBytes(of: &drag.pasteboard) { bytes in
        for (index, byte) in name.utf8.prefix(Int(WMH_PASTEBOARD_NAME_MAX) - 1).enumerated() {
          bytes[index] = byte
        }
      }
    }
    let limit: Duration =
      switch type {
      case WMH_DRAG_UPDATE: .seconds(3)
      case WMH_DRAG_DROP: .seconds(180)
      default: .milliseconds(100)
      }
    let serial = window.connection.send(drag)
    guard
      case .drag(let accepted, let operations) = window.connection.answer(to: serial, within: limit),
      accepted
    else { return [] }
    return type == WMH_DRAG_UPDATE ? NSDragOperation(rawValue: UInt(operations)) : .generic
  }
}

extension WineHostedView {
  override public func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard let window = programWindow, let host = window.host else { return [] }
    _ = host.drag(WMH_DRAG_ENTER, sender, onto: window)
    return host.drag(WMH_DRAG_UPDATE, sender, onto: window)
  }

  override public func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard let window = programWindow, let host = window.host else { return [] }
    return host.drag(WMH_DRAG_UPDATE, sender, onto: window)
  }

  override public func draggingExited(_ sender: (any NSDraggingInfo)?) {
    guard let window = programWindow, let host = window.host else { return }
    _ = host.drag(WMH_DRAG_LEAVE, sender, onto: window)
  }

  override public func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard let window = programWindow, let host = window.host else { return false }
    return !host.drag(WMH_DRAG_DROP, sender, onto: window).isEmpty
  }
}
