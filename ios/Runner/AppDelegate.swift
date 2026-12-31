import AVFoundation
import Flutter
import Network
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let devicePowerStreamHandler = DevicePowerStreamHandler()
  private let networkStatusStreamHandler = NetworkStatusStreamHandler()
  private var backgroundVideoObserver: NSObjectProtocol?

  deinit {
    if let observer = backgroundVideoObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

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

    // 充電・発熱状態（自動省電力用）。thermalLevel は Dart 側の
    // ThermalLevel コード（0=unknown, 1=nominal, 2=fair, 3=serious,
    // 4=critical）に正規化して送る。
    let devicePowerChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/device_power",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    devicePowerChannel.setMethodCallHandler { call, result in
      if call.method == "getState" {
        result(DevicePowerStreamHandler.currentState())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    let devicePowerEventChannel = FlutterEventChannel(
      name: "ytm_lyrics_ios/device_power_events",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    devicePowerEventChannel.setStreamHandler(devicePowerStreamHandler)

    let networkStatusEventChannel = FlutterEventChannel(
      name: "ytm_lyrics_ios/network_status_events",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    networkStatusEventChannel.setStreamHandler(networkStatusStreamHandler)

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

    TvDisplayBridge.shared.attachPhone(
      messenger: engineBridge.applicationRegistrar.messenger()
    )

    let tvPlatformChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/tv_platform",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    tvPlatformChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "isTv":
        result(false)
      case "getDeviceName":
        result(UIDevice.current.model)
      case "takeInitialTvLoginLink":
        result(TvLoginLinkBridge.shared.takePendingLink())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let tvLoginLinksChannel = FlutterEventChannel(
      name: "ytm_lyrics_ios/tv_login_links",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    tvLoginLinksChannel.setStreamHandler(TvLoginLinkBridge.shared)

    let discordPairLinkChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/discord_pair_link",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    discordPairLinkChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "takeInitialDiscordPairLink":
        result(DiscordPairLinkBridge.shared.takePendingLink())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let discordPairLinksChannel = FlutterEventChannel(
      name: "ytm_lyrics_ios/discord_pair_links",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    discordPairLinksChannel.setStreamHandler(DiscordPairLinkBridge.shared)

    let videoBackgroundChannel = FlutterMethodChannel(
      name: "ytm_lyrics_ios/video_background",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    videoBackgroundChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "prepareForBackgroundPlayback" {
        DispatchQueue.main.async {
          self?.applyVideoBackgroundPlaybackPolicy()
          result(nil)
        }
      } else if call.method == "startStats" {
        DispatchQueue.main.async {
          result(self?.videoStartStats())
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    if let existingObserver = backgroundVideoObserver {
      NotificationCenter.default.removeObserver(existingObserver)
    }
    backgroundVideoObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.applyVideoBackgroundPlaybackPolicy()
    }
  }

  /// Configures every AVPlayer attached to an AVPlayerLayer under connected
  /// window scenes to continue audio playback when the app enters background.
  private func applyVideoBackgroundPlaybackPolicy() {
    for player in layerPlayers()
    where player.audiovisualBackgroundPlaybackPolicy != .continuesIfPossible {
      player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
    }
  }

  /// Every distinct AVPlayer shown by a layer under the connected scenes.
  private func layerPlayers() -> [AVPlayer] {
    var players: [ObjectIdentifier: AVPlayer] = [:]
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows {
        if let rootLayer = window.rootViewController?.view.layer {
          collectPlayers(in: rootLayer, into: &players)
        }
      }
    }
    return Array(players.values)
  }

  private func collectPlayers(
    in layer: CALayer,
    into players: inout [ObjectIdentifier: AVPlayer]
  ) {
    if let playerLayer = layer as? AVPlayerLayer,
       let player = playerLayer.player {
      players[ObjectIdentifier(player)] = player
    }
    for sublayer in layer.sublayers ?? [] {
      collectPlayers(in: sublayer, into: &players)
    }
  }

  /// How the only video player spent its start, in numbers only: the log also
  /// holds addresses, which must not leave this method. Nil when it is unclear
  /// which player is meant or nothing was recorded yet.
  private func videoStartStats() -> [String: Double]? {
    let players = layerPlayers()
    guard players.count == 1,
          let events = players[0].currentItem?.accessLog()?.events,
          let first = events.first,
          let last = events.last
    else { return nil }
    // AVFoundation reports unknown values as negative.
    func sum(_ value: (AVPlayerItemAccessLogEvent) -> Double) -> Double {
      return events.reduce(0) { $0 + max(0, value($1)) }
    }
    return [
      "startupMs": first.startupTime * 1000,
      "requests": sum { Double($0.numberOfMediaRequests) },
      "transferMs": sum { $0.transferDuration } * 1000,
      "segmentMs": sum { $0.segmentsDownloadedDuration } * 1000,
      "bytes": sum { Double($0.numberOfBytesTransferred) },
      "stalls": sum { Double($0.numberOfStalls) },
      "indicatedBps": last.indicatedBitrate,
      "observedBps": last.observedBitrate,
    ]
  }
}

/// Bridges `kotone://app/tv-login` deep links from SceneDelegate to Flutter.
final class TvLoginLinkBridge: NSObject, FlutterStreamHandler {
  static let shared = TvLoginLinkBridge()

  private var pendingLink: String?
  private var eventSink: FlutterEventSink?

  private override init() {
    super.init()
  }

  static func isTvLoginUrl(_ url: URL) -> Bool {
    return url.scheme?.lowercased() == "kotone"
      && url.host?.lowercased() == "app"
      && url.path == "/tv-login"
  }

  func handle(_ url: URL) -> Bool {
    guard TvLoginLinkBridge.isTvLoginUrl(url) else { return false }
    let link = url.absoluteString
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if let sink = self.eventSink {
        sink(link)
      } else {
        self.pendingLink = link
      }
    }
    return true
  }

  func takePendingLink() -> String? {
    let link = pendingLink
    pendingLink = nil
    return link
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    if let link = pendingLink {
      pendingLink = nil
      DispatchQueue.main.async {
        events(link)
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

/// Bridges `kotone://app/discord-pair` deep links from SceneDelegate to Flutter.
final class DiscordPairLinkBridge: NSObject, FlutterStreamHandler {
  static let shared = DiscordPairLinkBridge()

  private var pendingLink: String?
  private var eventSink: FlutterEventSink?

  private override init() {
    super.init()
  }

  static func isDiscordPairUrl(_ url: URL) -> Bool {
    return url.scheme?.lowercased() == "kotone"
      && url.host?.lowercased() == "app"
      && url.path == "/discord-pair"
  }

  func handle(_ url: URL) -> Bool {
    guard DiscordPairLinkBridge.isDiscordPairUrl(url) else { return false }
    let link = url.absoluteString
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if let sink = self.eventSink {
        sink(link)
      } else {
        self.pendingLink = link
      }
    }
    return true
  }

  func takePendingLink() -> String? {
    let link = pendingLink
    pendingLink = nil
    return link
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    if let link = pendingLink {
      pendingLink = nil
      DispatchQueue.main.async {
        events(link)
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

/// UIDevice のバッテリー状態と ProcessInfo の thermalState を監視し、
/// 充電中かどうかと発熱段階を Dart 側へ流す。
class DevicePowerStreamHandler: NSObject, FlutterStreamHandler {
  private var eventSink: FlutterEventSink?

  static func currentState() -> [String: Any] {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    let batteryState = device.batteryState
    let charging: Bool?
    switch batteryState {
    case .charging, .full:
      charging = true
    case .unplugged:
      charging = false
    case .unknown:
      charging = nil
    @unknown default:
      charging = nil
    }
    let thermalLevel: Int
    switch ProcessInfo.processInfo.thermalState {
    case .nominal:
      thermalLevel = 1
    case .fair:
      thermalLevel = 2
    case .serious:
      thermalLevel = 3
    case .critical:
      thermalLevel = 4
    @unknown default:
      thermalLevel = 0
    }
    var state: [String: Any] = ["thermalLevel": thermalLevel]
    if let charging {
      state["charging"] = charging
    }
    return state
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    UIDevice.current.isBatteryMonitoringEnabled = true
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(emitState),
      name: UIDevice.batteryStateDidChangeNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(emitState),
      name: ProcessInfo.thermalStateDidChangeNotification,
      object: nil
    )
    emitState()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    NotificationCenter.default.removeObserver(self)
    return nil
  }

  @objc private func emitState() {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(DevicePowerStreamHandler.currentState())
    }
  }
}

/// Monitors default, physical (excluding `.other` VPN tunnels), and Wi-Fi paths
/// with `NWPathMonitor`, emitting non-sensitive snapshots to Dart on the main
/// thread. Main thread owns `eventSink`/`activeGeneration`/`activeSession`;
/// serial `queue` owns all mutable state inside `MonitorSession`.
final class NetworkStatusStreamHandler: NSObject, FlutterStreamHandler {
  private struct PathSnapshot: Equatable {
    let satisfied: Bool
    let primary: String
    let wifi: Bool
    let cellular: Bool
    let wired: Bool
    let other: Bool
    let expensive: Bool
    let constrained: Bool

    static let unavailable = PathSnapshot(
      satisfied: false, primary: "none", wifi: false, cellular: false,
      wired: false, other: false, expensive: false, constrained: false
    )

    static func from(_ path: NWPath) -> PathSnapshot {
      PathSnapshot(
        satisfied: path.status == .satisfied,
        primary: interfaceTypeName(path.availableInterfaces.first?.type),
        wifi: path.usesInterfaceType(.wifi),
        cellular: path.usesInterfaceType(.cellular),
        wired: path.usesInterfaceType(.wiredEthernet),
        other: path.usesInterfaceType(.other),
        expensive: path.isExpensive,
        constrained: path.isConstrained
      )
    }

    private static func interfaceTypeName(_ type: NWInterface.InterfaceType?) -> String {
      switch type {
      case .wifi: return "wifi"
      case .cellular: return "cellular"
      case .wiredEthernet: return "wired"
      case .other: return "other"
      case .loopback: return "loopback"
      case .none: return "none"
      @unknown default: return "none"
      }
    }

    func toDictionary() -> [String: Any] {
      [
        "satisfied": satisfied, "primary": primary,
        "wifi": wifi, "cellular": cellular, "wired": wired, "other": other,
        "expensive": expensive, "constrained": constrained,
      ]
    }
  }

  private struct CombinedSnapshot: Equatable {
    let defaultPath: PathSnapshot
    let physicalPath: PathSnapshot
    let wifiPath: PathSnapshot

    func toPayload() -> [String: Any] {
      [
        "kind": "ios_path",
        "default": defaultPath.toDictionary(),
        "physical": physicalPath.toDictionary(),
        "wifi": wifiPath.toDictionary(),
      ]
    }
  }

  private final class MonitorSession {
    private static let initialTimeoutSeconds: TimeInterval = 2.0
    private static let debounceSeconds: TimeInterval = 0.35

    private let queue: DispatchQueue
    private let generation: Int
    private let onEmit: (Int, [String: Any]) -> Void
    private var monitors: [NWPathMonitor] = []
    private var defaultSnapshot: PathSnapshot?
    private var physicalSnapshot: PathSnapshot?
    private var wifiSnapshot: PathSnapshot?
    private var lastSent: CombinedSnapshot?
    private var hasEmittedInitial = false
    private var isCancelled = false
    private var initialTimeoutWork: DispatchWorkItem?
    private var debounceWork: DispatchWorkItem?

    init(queue: DispatchQueue, generation: Int, onEmit: @escaping (Int, [String: Any]) -> Void) {
      self.queue = queue
      self.generation = generation
      self.onEmit = onEmit
    }

    func start() {
      guard !isCancelled else { return }
      let defMon = NWPathMonitor()
      let phyMon = NWPathMonitor(prohibitedInterfaceTypes: [.other])
      let wfMon = NWPathMonitor(requiredInterfaceType: .wifi)
      monitors = [defMon, phyMon, wfMon]

      defMon.pathUpdateHandler = { [weak self] path in
        self?.defaultSnapshot = .from(path)
        self?.handlePathUpdate()
      }
      phyMon.pathUpdateHandler = { [weak self] path in
        self?.physicalSnapshot = .from(path)
        self?.handlePathUpdate()
      }
      wfMon.pathUpdateHandler = { [weak self] path in
        self?.wifiSnapshot = .from(path)
        self?.handlePathUpdate()
      }

      let timeoutWork = DispatchWorkItem { [weak self] in
        guard let self, !self.isCancelled, !self.hasEmittedInitial else { return }
        self.emitNow()
      }
      initialTimeoutWork = timeoutWork
      queue.asyncAfter(deadline: .now() + Self.initialTimeoutSeconds, execute: timeoutWork)
      monitors.forEach { $0.start(queue: queue) }
    }

    func cancel() {
      guard !isCancelled else { return }
      isCancelled = true
      initialTimeoutWork?.cancel(); initialTimeoutWork = nil
      debounceWork?.cancel(); debounceWork = nil
      monitors.forEach { $0.cancel() }; monitors.removeAll()
      defaultSnapshot = nil; physicalSnapshot = nil; wifiSnapshot = nil; lastSent = nil
    }

    private func handlePathUpdate() {
      guard !isCancelled else { return }
      if !hasEmittedInitial {
        if defaultSnapshot != nil && physicalSnapshot != nil && wifiSnapshot != nil { emitNow() }
        return
      }
      debounceWork?.cancel()
      let work = DispatchWorkItem { [weak self] in self?.emitNow() }
      debounceWork = work
      queue.asyncAfter(deadline: .now() + Self.debounceSeconds, execute: work)
    }

    private func emitNow() {
      guard !isCancelled else { return }
      initialTimeoutWork?.cancel(); initialTimeoutWork = nil
      debounceWork?.cancel(); debounceWork = nil
      hasEmittedInitial = true
      let combined = CombinedSnapshot(
        defaultPath: defaultSnapshot ?? .unavailable,
        physicalPath: physicalSnapshot ?? .unavailable,
        wifiPath: wifiSnapshot ?? .unavailable
      )
      guard combined != lastSent else { return }
      lastSent = combined
      onEmit(generation, combined.toPayload())
    }
  }

  private let queue = DispatchQueue(label: "io.github.hisame1119.kotone.network_status")
  private var eventSink: FlutterEventSink?
  private var activeGeneration: Int = 0
  private var activeSession: MonitorSession?

  deinit {
    if let old = activeSession { queue.async { old.cancel() } }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    activeGeneration += 1
    let gen = activeGeneration
    stopActiveSession()
    eventSink = events
    let session = MonitorSession(queue: queue, generation: gen) { [weak self] emittedGen, payload in
      DispatchQueue.main.async {
        guard let self, self.activeGeneration == emittedGen else { return }
        self.eventSink?(payload)
      }
    }
    activeSession = session
    queue.async { session.start() }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    activeGeneration += 1
    eventSink = nil
    stopActiveSession()
    return nil
  }

  private func stopActiveSession() {
    guard let old = activeSession else { return }
    activeSession = nil
    queue.async { old.cancel() }
  }
}
