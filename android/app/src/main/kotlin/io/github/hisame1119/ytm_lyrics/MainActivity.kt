package io.github.hisame1119.ytm_lyrics

import android.content.ComponentName
import android.content.pm.PackageManager
import android.view.WindowManager
import android.webkit.CookieManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
  companion object {
    private const val DEFAULT_ALIAS = ".MainActivityDefault"
    private val ALTERNATE_ICON_ALIASES: Map<String, String> = mapOf(
      "kotone_current_sunset" to ".IconAlias_current_sunset",
      "kotone_current_amber" to ".IconAlias_current_amber",
      "kotone_current_emerald" to ".IconAlias_current_emerald",
      "kotone_current_ocean" to ".IconAlias_current_ocean",
      "kotone_current_violet" to ".IconAlias_current_violet",
      "kotone_current_mono" to ".IconAlias_current_mono",
      "kotone_a_rose" to ".IconAlias_a_rose",
      "kotone_a_sunset" to ".IconAlias_a_sunset",
      "kotone_a_amber" to ".IconAlias_a_amber",
      "kotone_a_emerald" to ".IconAlias_a_emerald",
      "kotone_a_ocean" to ".IconAlias_a_ocean",
      "kotone_a_violet" to ".IconAlias_a_violet",
      "kotone_a_mono" to ".IconAlias_a_mono",
      "kotone_k3_rose" to ".IconAlias_k3_rose",
      "kotone_k3_sunset" to ".IconAlias_k3_sunset",
      "kotone_k3_amber" to ".IconAlias_k3_amber",
      "kotone_k3_emerald" to ".IconAlias_k3_emerald",
      "kotone_k3_ocean" to ".IconAlias_k3_ocean",
      "kotone_k3_violet" to ".IconAlias_k3_violet",
      "kotone_k3_mono" to ".IconAlias_k3_mono",
      "kotone_ytm_rose" to ".IconAlias_ytm_rose",
      "kotone_ytm_sunset" to ".IconAlias_ytm_sunset",
      "kotone_ytm_amber" to ".IconAlias_ytm_amber",
      "kotone_ytm_emerald" to ".IconAlias_ytm_emerald",
      "kotone_ytm_ocean" to ".IconAlias_ytm_ocean",
      "kotone_ytm_violet" to ".IconAlias_ytm_violet",
      "kotone_ytm_mono" to ".IconAlias_ytm_mono",
      "kotone_ytm_flat_rose" to ".IconAlias_ytm_flat_rose",
      "kotone_ytm_flat_sunset" to ".IconAlias_ytm_flat_sunset",
      "kotone_ytm_flat_amber" to ".IconAlias_ytm_flat_amber",
      "kotone_ytm_flat_emerald" to ".IconAlias_ytm_flat_emerald",
      "kotone_ytm_flat_ocean" to ".IconAlias_ytm_flat_ocean",
      "kotone_ytm_flat_violet" to ".IconAlias_ytm_flat_violet",
      "kotone_ytm_flat_mono" to ".IconAlias_ytm_flat_mono",
    )
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/wkwebview_cookies",
    ).setMethodCallHandler { call, result ->
      if (call.method == "getYouTubeCookies") {
        result.success(readYouTubeCookies())
      } else {
        result.notImplemented()
      }
    }

    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/keep_screen_on",
    ).setMethodCallHandler { call, result ->
      if (call.method == "setEnabled") {
        val enabled = call.argument<Boolean>("enabled") ?: false
        runOnUiThread {
          if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
          } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
          }
          result.success(null)
        }
      } else {
        result.notImplemented()
      }
    }

    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/app_icon",
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "isSupported" -> result.success(true)
        "getCurrentIcon" -> result.success(getCurrentIconName())
        "setIcon" -> {
          val rawName = call.argument<String>("iconName")
          val targetName = if (rawName.isNullOrEmpty()) null else rawName
          try {
            applyAppIcon(targetName)
            result.success(null)
          } catch (e: IllegalArgumentException) {
            result.error("INVALID_ICON", e.message, null)
          } catch (e: Exception) {
            result.error("SET_ICON_FAILED", e.message, null)
          }
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun getCurrentIconName(): String? {
    val pm = applicationContext.packageManager
    val pkg = applicationContext.packageName
    for ((iconName, aliasSuffix) in ALTERNATE_ICON_ALIASES) {
      val component = ComponentName(pkg, "$pkg$aliasSuffix")
      if (pm.getComponentEnabledSetting(component) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
        return iconName
      }
    }
    return null
  }

  private fun applyAppIcon(iconName: String?) {
    val targetAlias = if (iconName == null) {
      DEFAULT_ALIAS
    } else {
      ALTERNATE_ICON_ALIASES[iconName]
        ?: throw IllegalArgumentException("Unknown app icon: $iconName")
    }
    val pm = applicationContext.packageManager
    val pkg = applicationContext.packageName
    val allAliases = listOf(DEFAULT_ALIAS) + ALTERNATE_ICON_ALIASES.values

    // 有効にするエイリアスを先に切り替えてから他を無効化する。
    val targetComponent = ComponentName(pkg, "$pkg$targetAlias")
    pm.setComponentEnabledSetting(
      targetComponent,
      PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
      PackageManager.DONT_KILL_APP,
    )
    for (alias in allAliases) {
      if (alias == targetAlias) continue
      val component = ComponentName(pkg, "$pkg$alias")
      val currentState = pm.getComponentEnabledSetting(component)
      if (currentState != PackageManager.COMPONENT_ENABLED_STATE_DISABLED) {
        pm.setComponentEnabledSetting(
          component,
          PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
          PackageManager.DONT_KILL_APP,
        )
      }
    }
  }

  private fun readYouTubeCookies(): String {
    val cookieManager = CookieManager.getInstance()
    cookieManager.flush()

    val orderedMap = linkedMapOf<String, String>()
    for (url in listOf(
      "https://music.youtube.com",
      "https://www.youtube.com",
      "https://youtube.com",
    )) {
      parseCookieString(cookieManager.getCookie(url), orderedMap)
    }

    val hasYtSapisid =
      orderedMap.containsKey("SAPISID") ||
        orderedMap.containsKey("__Secure-3PAPISID") ||
        orderedMap.containsKey("__Secure-1PAPISID")
    if (!hasYtSapisid) {
      return ""
    }

    for (url in listOf(
      "https://accounts.google.com",
      "https://google.com",
    )) {
      parseCookieString(cookieManager.getCookie(url), orderedMap)
    }

    return orderedMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
  }

  private fun parseCookieString(
    raw: String?,
    target: MutableMap<String, String>,
  ) {
    if (raw.isNullOrBlank()) return
    for (part in raw.split(";")) {
      val trimmed = part.trim()
      val eqIndex = trimmed.indexOf('=')
      if (eqIndex <= 0) continue
      val name = trimmed.substring(0, eqIndex).trim()
      val value = trimmed.substring(eqIndex + 1).trim()
      if (name.isEmpty() || value.isEmpty()) continue
      target.putIfAbsent(name, value)
    }
  }
}
