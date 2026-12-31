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

/// Lyrics screen on an external display (AirPlay Screen Mirroring or cable).
///
/// Leaves the scene without a window while TV casting is disabled in this build
/// so iOS stays in standard screen mirroring mode.
final class TvDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  private weak var windowScene: UIWindowScene?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    self.windowScene = windowScene
    TvDisplayBridge.shared.sceneConnected(self, windowScene: windowScene)
  }

  func attachWindow(rootViewController: UIViewController) {
    guard let windowScene else { return }
    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = rootViewController
    window.isHidden = false
    self.window = window
  }

  func detachWindow() {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
  }

  func sceneDidDisconnect(_ scene: UIScene) {
    detachWindow()
    windowScene = nil
    TvDisplayBridge.shared.sceneDisconnected(self)
  }
}

/// Bridges the phone Flutter engine, the external display Flutter engine and
/// the system AirPlay/Bluetooth route picker.
final class TvDisplayBridge: NSObject {
  static let shared = TvDisplayBridge()

  private var phone: FlutterMethodChannel?
  private var tv: FlutterMethodChannel?
  private var engine: FlutterEngine?
  private var tvReady = false
  private var isEnabled = false
  private var observingRoute = false
  private weak var connectedDelegate: TvDisplaySceneDelegate?
  private weak var connectedScene: UIWindowScene?
  private var lastSong: Any?
  private var lastPosition: Any?
  private var picker: AVRoutePickerView?

  private override init() {
    super.init()
  }

  func attachPhone(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/tv_display",
      binaryMessenger: messenger
    )
    phone = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "enable":
        self.enable()
        result(self.statePayload())
      case "song":
        self.lastSong = call.arguments
        if self.tvReady {
          self.tv?.invokeMethod("song", arguments: call.arguments)
        }
        result(nil)
      case "position":
        self.lastPosition = call.arguments
        if self.tvReady {
          self.tv?.invokeMethod("position", arguments: call.arguments)
        }
        result(nil)
      case "openRoutePicker":
        self.openRoutePicker()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func enable() {
    isEnabled = true
    if !observingRoute {
      observingRoute = true
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(routeChanged(_:)),
        name: AVAudioSession.routeChangeNotification,
        object: nil
      )
    }
    if connectedDelegate != nil, connectedScene != nil, engine == nil {
      startScreen()
    }
    log("enabled showing=\(engine != nil) route=\(routePortTypes())")
  }

  func sceneConnected(
    _ delegate: TvDisplaySceneDelegate,
    windowScene: UIWindowScene
  ) {
    let size = windowScene.screen.bounds.size
    log(
      "scene connect \(Int(size.width))x\(Int(size.height)) scale=\(windowScene.screen.scale) enabled=\(isEnabled)"
    )
    if let previous = connectedDelegate, previous !== delegate {
      stopScreen()
    }
    connectedDelegate = delegate
    connectedScene = windowScene
    if isEnabled {
      startScreen()
      notifyState()
    }
  }

  func sceneDisconnected(_ delegate: TvDisplaySceneDelegate) {
    log("scene disconnect route=\(routePortTypes())")
    guard connectedDelegate === delegate else { return }
    connectedDelegate = nil
    connectedScene = nil
    let wasShowing = engine != nil
    stopScreen()
    if isEnabled && wasShowing {
      notifyState()
    }
  }

  private func startScreen() {
    guard let delegate = connectedDelegate else { return }
    stopScreen()
    let engine = FlutterEngine(
      name: "tv_display",
      project: nil,
      allowHeadlessExecution: true
    )
    let ok = engine.run(withEntrypoint: "tvDisplayMain")
    log("engine run=\(ok)")
    guard ok else {
      engine.destroyContext()
      return
    }
    self.engine = engine
    tvReady = false
    let channel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/tv_display_screen",
      binaryMessenger: engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "ready", let self {
        self.tvReady = true
        self.log("screen ready")
        if let song = self.lastSong {
          channel.invokeMethod("song", arguments: song)
        }
        if let position = self.lastPosition {
          channel.invokeMethod("position", arguments: position)
        }
      }
      result(nil)
    }
    tv = channel
    let controller = FlutterViewController(
      engine: engine,
      nibName: nil,
      bundle: nil
    )
    delegate.attachWindow(rootViewController: controller)
  }

  private func stopScreen() {
    tvReady = false
    tv?.setMethodCallHandler(nil)
    tv = nil
    connectedDelegate?.detachWindow()
    engine?.destroyContext()
    engine = nil
  }

  private func isAirPlayAudioActive() -> Bool {
    AVAudioSession.sharedInstance().currentRoute.outputs.contains {
      $0.portType == .airPlay
    }
  }

  /// Port types only. Port names can hold personal names.
  private func routePortTypes() -> String {
    AVAudioSession.sharedInstance().currentRoute.outputs
      .map { $0.portType.rawValue }
      .joined(separator: "+")
  }

  private func statePayload() -> [String: Any] {
    [
      "showing": engine != nil,
      "airPlayAudio": isAirPlayAudioActive(),
    ]
  }

  private func notifyState() {
    phone?.invokeMethod("state", arguments: statePayload())
  }

  private func log(_ message: String) {
    NSLog("[kotone] [airplay] %@", message)
    phone?.invokeMethod("log", arguments: message)
  }

  @objc private func routeChanged(_ note: Notification) {
    let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
    DispatchQueue.main.async { [weak self] in
      guard let self, self.isEnabled else { return }
      self.log("route=\(self.routePortTypes()) reason=\(reason)")
      self.notifyState()
    }
  }

  private func openRoutePicker() {
    let appWindows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.session.role == .windowApplication }
      .flatMap { $0.windows }
    guard let window = appWindows.first(where: { $0.isKeyWindow }) ?? appWindows.first else {
      log("picker no window")
      return
    }
    let view = picker ?? AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    picker = view
    view.alpha = 0.01
    if view.superview !== window {
      window.addSubview(view)
    }
    let button = view.subviews.compactMap { $0 as? UIButton }.first
    log("picker button=\(button != nil)")
    button?.sendActions(for: .touchUpInside)
  }
}
