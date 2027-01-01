import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // The only window is the SDL window, owned by Dart. Dart tears it down and
  // then exits the process itself; auto-terminating here would shut the
  // engine down while Dart is still inside SDL_Quit.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  var engine: FlutterEngine?

  override func applicationDidFinishLaunching(_ notification: Notification) {
    engine = FlutterEngine(name: "project", project: nil)
    RegisterGeneratedPlugins(registry: engine!)
    engine?.run(withEntrypoint:nil)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
