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
