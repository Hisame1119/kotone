import Flutter
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    application.isIdleTimerDisabled = false
    super.applicationDidEnterBackground(application)
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    application.isIdleTimerDisabled = false
    super.applicationWillTerminate(application)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // リリースビルドで Dart の print がシステムログに出ないため、
    // 診断行だけ NSLog へ流す（識別情報・秘密情報は Dart 側で渡さない）。
    let deviceLogChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/device_log",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    deviceLogChannel.setMethodCallHandler { call, result in
      if call.method == "log", let message = call.arguments as? String {
        NSLog("[kotone] %@", message)
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let cookieChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/wkwebview_cookies",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    cookieChannel.setMethodCallHandler { call, result in
      if call.method == "getYouTubeCookies" {
        DispatchQueue.main.async {
          WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            var ytMap: [String: String] = [:]
            var googleMap: [String: String] = [:]
            for cookie in cookies {
              let domain = cookie.domain.lowercased()
              if domain == "youtube.com" || domain.hasSuffix(".youtube.com") {
                if domain == "music.youtube.com" || ytMap[cookie.name] == nil {
                  ytMap[cookie.name] = cookie.value
                }
              } else if domain == "google.com" || domain.hasSuffix(".google.com") {
                if googleMap[cookie.name] == nil {
                  googleMap[cookie.name] = cookie.value
                }
              }
            }
            let ytAuthKeys = ["SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID"]
            let hasYouTubeAuthCookie = ytAuthKeys.contains {
              guard let val = ytMap[$0] else { return false }
              return !val.isEmpty
            }
            guard hasYouTubeAuthCookie else {
              result("")
              return
            }
            var merged = googleMap
            for (k, v) in ytMap {
              merged[k] = v
            }
            let header = merged.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            result(header)
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let keepScreenOnChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/keep_screen_on",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    keepScreenOnChannel.setMethodCallHandler { call, result in
      if call.method == "setEnabled" {
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = enabled
          result(nil)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let appIconChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/app_icon",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    appIconChannel.setMethodCallHandler { call, result in
      DispatchQueue.main.async {
        switch call.method {
        case "isSupported":
          result(UIApplication.shared.supportsAlternateIcons)
        case "getCurrentIcon":
          result(UIApplication.shared.alternateIconName)
        case "setIcon":
          guard UIApplication.shared.supportsAlternateIcons else {
            result(
              FlutterError(
                code: "UNSUPPORTED",
                message: "Alternate app icons are not supported on this device.",
                details: nil
              )
            )
            return
          }
          let args = call.arguments as? [String: Any]
          let rawName = args?["iconName"] as? String
          let iconName = (rawName?.isEmpty ?? true) ? nil : rawName
          UIApplication.shared.setAlternateIconName(iconName) { error in
            if let error = error {
              result(
                FlutterError(
                  code: "SET_ICON_FAILED",
                  message: error.localizedDescription,
                  details: nil
                )
              )
            } else {
              result(nil)
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
