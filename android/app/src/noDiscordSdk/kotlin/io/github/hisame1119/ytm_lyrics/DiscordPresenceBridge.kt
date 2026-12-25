package io.github.hisame1119.ytm_lyrics

import android.app.Activity

/**
 * No-op Discord Rich Presence bridge compiled when `discord_partner_sdk.aar`
 * is not bundled with the build.
 */
object DiscordPresenceBridge {
  fun onActivityCreated(activity: Activity) {}

  fun onActivityDestroyed(activity: Activity) {}

  fun isSdkBundled(): Boolean = false

  fun updatePresence(
    appId: String,
    name: String,
    details: String,
    state: String?,
    largeText: String?,
    largeImageUrl: String?,
    startTimestampMs: Long,
    endTimestampMs: Long?,
    statusDisplayType: String,
  ): Boolean = false

  fun clearPresence(): Boolean = true
}
