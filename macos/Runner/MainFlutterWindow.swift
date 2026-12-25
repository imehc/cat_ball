import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var activeSecurityScopedUrls: [URL] = []

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerFolderBookmarkChannel(controller: flutterViewController)

    super.awakeFromNib()
  }

  private func registerFolderBookmarkChannel(controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "gomao/folder_bookmarks",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "createBookmark":
        guard
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          !path.isEmpty
        else {
          result(nil)
          return
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        do {
          let data = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
          )
          result(data.base64EncodedString())
        } catch {
          result(nil)
        }

      case "restoreBookmark":
        guard
          let args = call.arguments as? [String: Any],
          let base64 = args["bookmark"] as? String,
          let data = Data(base64Encoded: base64)
        else {
          result(["ok": false])
          return
        }
        do {
          var isStale = false
          let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
          )
          let started = url.startAccessingSecurityScopedResource()
          if started {
            self?.activeSecurityScopedUrls.append(url)
          }
          var refreshed: String? = nil
          if isStale && started {
            if let freshData = try? url.bookmarkData(
              options: [.withSecurityScope],
              includingResourceValuesForKeys: nil,
              relativeTo: nil
            ) {
              refreshed = freshData.base64EncodedString()
            }
          }
          result([
            "ok": started,
            "path": url.path,
            "refreshedBookmark": refreshed as Any,
          ])
        } catch {
          result(["ok": false])
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
