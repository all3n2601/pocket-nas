import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Key the window frame is remembered under between launches.
  private static let frameName = "PocketNasMainWindow"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // The desktop layout (sidebar, rail) needs room: never shrink below 900x600.
    self.contentMinSize = NSSize(width: 900, height: 600)

    // Reuse last session's frame; the first launch opens 1180x780, centred.
    if !self.setFrameUsingName(MainFlutterWindow.frameName) {
      self.setContentSize(NSSize(width: 1180, height: 780))
      self.center()
    }
    self.setFrameAutosaveName(MainFlutterWindow.frameName)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
