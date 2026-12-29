import AVFoundation
import AVKit
import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    for context in connectionOptions.urlContexts {
      if !TvLoginLinkBridge.shared.handle(context.url) {
        _ = DiscordPairLinkBridge.shared.handle(context.url)
      }
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    var unhandled = Set<UIOpenURLContext>()
    for context in URLContexts {
      if !TvLoginLinkBridge.shared.handle(context.url)
        && !DiscordPairLinkBridge.shared.handle(context.url)
      {
        unhandled.insert(context)
      }
    }
    if !unhandled.isEmpty {
      super.scene(scene, openURLContexts: unhandled)
    }
  }
}

/// Lyrics screen on an external display (screen mirroring or cable).
final class TvDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    let size = windowScene.screen.bounds.size
    TvDisplayBridge.shared.log(
      "scene connect \(Int(size.width))x\(Int(size.height)) scale=\(windowScene.screen.scale)")
    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = TvDisplayBridge.shared.startScreen()
    window.isHidden = false
    self.window = window
  }

  func sceneDidBecomeActive(_ scene: UIScene) {
    TvDisplayBridge.shared.log("scene active")
  }

  func sceneWillResignActive(_ scene: UIScene) {
    TvDisplayBridge.shared.log("scene inactive")
  }

  func sceneDidEnterBackground(_ scene: UIScene) {
    TvDisplayBridge.shared.log("scene background")
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    TvDisplayBridge.shared.log("scene disconnect")
    window?.rootViewController = nil
    window = nil
    TvDisplayBridge.shared.stopScreen()
  }
}

/// Passes the current song from the app to the external display.
final class TvDisplayBridge: NSObject {
  static let shared = TvDisplayBridge()

  private var phone: FlutterMethodChannel?
  private var tv: FlutterMethodChannel?
  private var engine: FlutterEngine?
  private var tvReady = false
  private var lastSong: Any?
  private var lastPosition: Any?
  private var early: [String] = []
  private var picker: AVRoutePickerView?

  func log(_ message: String) {
    NSLog("[kotone] [airplay] %@", message)
    if let phone {
      phone.invokeMethod("log", arguments: message)
    } else {
      early.append(message)
    }
  }

  func attachPhone(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/tv_display", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "isShowing":
        self.early.forEach { channel.invokeMethod("log", arguments: $0) }
        self.early = []
        self.phone = channel
        self.log("ios=\(UIDevice.current.systemVersion) route=\(self.route())")
        result(self.engine != nil)
      case "song":
        self.lastSong = call.arguments
        if self.tvReady { self.tv?.invokeMethod("song", arguments: call.arguments) }
        result(nil)
      case "position":
        self.lastPosition = call.arguments
        if self.tvReady { self.tv?.invokeMethod("position", arguments: call.arguments) }
        result(nil)
      case "openRoutePicker":
        self.openRoutePicker()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(routeChanged(_:)),
      name: AVAudioSession.routeChangeNotification, object: nil)
    center.addObserver(
      self, selector: #selector(protectedDataGone),
      name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
    center.addObserver(
      self, selector: #selector(enteredBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground),
      name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  func startScreen() -> UIViewController {
    let engine = FlutterEngine(
      name: "tv_display", project: nil, allowHeadlessExecution: true)
    let ok = engine.run(withEntrypoint: "tvDisplayMain")
    log("engine run=\(ok)")
    self.engine = engine
    tvReady = false
    let channel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/tv_display_screen", binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "ready", let self {
        self.tvReady = true
        self.log("screen ready")
        if let song = self.lastSong { channel.invokeMethod("song", arguments: song) }
        if let position = self.lastPosition {
          channel.invokeMethod("position", arguments: position)
        }
      }
      result(nil)
    }
    tv = channel
    phone?.invokeMethod("showing", arguments: true)
    return FlutterViewController(engine: engine, nibName: nil, bundle: nil)
  }

  func stopScreen() {
    tvReady = false
    tv?.setMethodCallHandler(nil)
    tv = nil
    engine?.destroyContext()
    engine = nil
    phone?.invokeMethod("showing", arguments: false)
  }

  /// Port types only. Port names can hold personal names.
  private func route() -> String {
    AVAudioSession.sharedInstance().currentRoute.outputs
      .map { $0.portType.rawValue }.joined(separator: "+")
  }

  @objc private func routeChanged(_ note: Notification) {
    let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
    DispatchQueue.main.async { self.log("route=\(self.route()) reason=\(reason)") }
  }

  @objc private func protectedDataGone() { log("phone locked route=\(route())") }
  @objc private func enteredBackground() { log("app background route=\(route())") }
  @objc private func willEnterForeground() { log("app foreground route=\(route())") }

  private func openRoutePicker() {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.session.role == .windowApplication }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    guard let window else { return log("picker no window") }
    let view = picker ?? AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    picker = view
    view.alpha = 0.01
    if view.superview !== window { window.addSubview(view) }
    let button = view.subviews.compactMap { $0 as? UIButton }.first
    log("picker button=\(button != nil)")
    button?.sendActions(for: .touchUpInside)
  }
}
