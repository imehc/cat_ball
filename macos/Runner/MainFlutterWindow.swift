import Cocoa
import FlutterMacOS
import IOKit.ps
import bitsdojo_window_macos

class MainFlutterWindow: BitsdojoWindow {
    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)
        
        let batteryChannel = FlutterMethodChannel(
            name: "cat_ball.example.com/battery",
            binaryMessenger: flutterViewController.engine.binaryMessenger)
        batteryChannel.setMethodCallHandler { (call, result) in
            // This method is invoked on the UI thread.
            switch call.method {
            case "getBatteryLevel":
                guard let level = getBatteryLevel() else {
                    result(
                        FlutterError(
                            code: "UNAVAILABLE",
                            message: "Battery level not available",
                            details: nil))
                    return
                }
                result(level)
            default:
                result(FlutterMethodNotImplemented)
            }
            // Handle battery messages.
        }
        
        RegisterGeneratedPlugins(registry: flutterViewController)
        
        super.awakeFromNib()
    }
    
    override func bitsdojo_window_configure() -> UInt {
        return BDW_CUSTOM_FRAME | BDW_HIDE_ON_STARTUP
    }
    
    private func getBatteryLevel() -> Int? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources: Array<CFTypeRef> = IOPSCopyPowerSourcesList(info).takeRetainedValue() as Array
        if let source = sources.first {
            let description =
            IOPSGetPowerSourceDescription(info, source).takeUnretainedValue() as! [String: AnyObject]
            if let level = description[kIOPSCurrentCapacityKey] as? Int {
                return level
            }
        }
        return nil
    }
}
