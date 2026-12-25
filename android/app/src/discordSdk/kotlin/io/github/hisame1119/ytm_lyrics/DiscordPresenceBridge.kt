package io.github.hisame1119.ytm_lyrics

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.discord.socialsdk.DiscordSocialSdkInit

/**
 * Publishes Rich Presence through the installed Discord app without account
 * linking. Compiled only when `discord_partner_sdk.aar` is bundled.
 *
 * Process-wide, because the Flutter engine and background playback outlive the
 * activity. All calls and SDK callbacks run on the main thread. The SDK is not
 * loaded until the first update, so nothing runs while the setting is off.
 */
object DiscordPresenceBridge {
  private const val TAG = "KotoneDiscord"
  private const val PUMP_INTERVAL_MS = 200L

  /** Time for a clear to reach Discord before the connection is released. */
  private const val RELEASE_DELAY_MS = 3_000L

  private val handler = Handler(Looper.getMainLooper())
  private var activity: Activity? = null
  private var initialized = false
  private var clientActive = false

  private val pump =
    object : Runnable {
      override fun run() {
        if (!clientActive) return
        if (nativePump()) {
          handler.postDelayed(this, PUMP_INTERVAL_MS)
        } else {
          // Discord is missing or signed out. Reconnect on the next update.
          release()
        }
      }
    }

  private val releaseTask = Runnable { release() }

  fun onActivityCreated(activity: Activity) {
    if (initialized) {
      DiscordSocialSdkInit.setEngineActivity(activity)
    } else {
      this.activity = activity
    }
  }

  fun onActivityDestroyed(activity: Activity) {
    if (this.activity === activity) this.activity = null
  }

  fun isSdkBundled(): Boolean = true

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
  ): Boolean {
    val id = appId.toULongOrNull() ?: return false
    if (!ensureInitialized()) return false
    handler.removeCallbacks(releaseTask)
    val accepted =
      nativeUpdate(
        id.toLong(),
        name.toByteArray(),
        details.toByteArray(),
        state?.toByteArray(),
        largeText?.toByteArray(),
        largeImageUrl?.toByteArray(),
        startTimestampMs,
        endTimestampMs ?: 0L,
        when (statusDisplayType) {
          "name" -> 0
          "state" -> 1
          else -> 2
        },
      )
    if (accepted) startPump()
    return accepted
  }

  fun clearPresence(): Boolean {
    if (!clientActive) return true
    nativeClear()
    handler.removeCallbacks(releaseTask)
    handler.postDelayed(releaseTask, RELEASE_DELAY_MS)
    return true
  }

  private fun ensureInitialized(): Boolean {
    if (initialized) return true
    val current = activity ?: return false
    return try {
      DiscordSocialSdkInit.setEngineActivity(current)
      System.loadLibrary("kotone_discord_presence")
      initialized = true
      activity = null
      true
    } catch (e: Throwable) {
      Log.w(TAG, "init failed: ${e.javaClass.simpleName}")
      false
    }
  }

  private fun startPump() {
    clientActive = true
    handler.removeCallbacks(pump)
    handler.postDelayed(pump, PUMP_INTERVAL_MS)
  }

  private fun release() {
    handler.removeCallbacks(pump)
    handler.removeCallbacks(releaseTask)
    if (!clientActive) return
    clientActive = false
    nativeRelease()
  }

  private external fun nativeUpdate(
    applicationId: Long,
    name: ByteArray,
    details: ByteArray,
    state: ByteArray?,
    largeText: ByteArray?,
    largeImage: ByteArray?,
    startMs: Long,
    endMs: Long,
    statusDisplayType: Int,
  ): Boolean

  private external fun nativePump(): Boolean

  private external fun nativeClear()

  private external fun nativeRelease()
}
