package io.github.hisame1119.ytm_lyrics

import android.app.UiModeManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.WeakHashMap

private val discordPresenceEngineListener =
  object : FlutterEngine.EngineLifecycleListener {
    override fun onPreEngineRestart() {
      clearPresence()
    }

    override fun onEngineWillDestroy() {
      clearPresence()
    }

    private fun clearPresence() {
      try {
        DiscordPresenceBridge.clearPresence()
      } catch (_: Throwable) {
      }
    }
  }

// Engines whose network status channel is already set up. A recreated activity
// attaches to the same cached engine, and Dart does not listen again, so the
// handler that owns the running subscription must stay in place.
private val networkStatusEngines = WeakHashMap<FlutterEngine, Boolean>()

// Engine-scoped network status handler so AudioServiceActivity's cached
// FlutterEngine keeps receiving updates across Activity recreation and cleans
// up when the engine restarts or is destroyed.
private class NetworkStatusStreamHandler(
  private val appContext: Context,
) : EventChannel.StreamHandler, FlutterEngine.EngineLifecycleListener {
  private val mainHandler = Handler(Looper.getMainLooper())
  private var networkStatusSink: EventChannel.EventSink? = null
  private var networkCallback: ConnectivityManager.NetworkCallback? = null

  override fun onPreEngineRestart() {
    cleanup()
  }

  override fun onEngineWillDestroy() {
    cleanup()
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    unregisterNetworkCallback()
    networkStatusSink = events
    if (events == null) return
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
      emitNetworkStatus(events, "unsupported")
      return
    }
    val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    if (cm == null) {
      emitNetworkStatus(events, "unsupported")
      return
    }
    val callback = object : ConnectivityManager.NetworkCallback() {
      override fun onAvailable(network: Network) {
        // getNetworkCapabilities can transiently return null on onAvailable;
        // wait for onCapabilitiesChanged instead of emitting a false offline.
        val caps = cm.getNetworkCapabilities(network) ?: return
        emitNetworkStatus(events, classifyNetworkCapabilities(caps))
      }

      override fun onCapabilitiesChanged(
        network: Network,
        networkCapabilities: NetworkCapabilities,
      ) {
        emitNetworkStatus(
          events,
          classifyNetworkCapabilities(networkCapabilities),
        )
      }

      override fun onLost(network: Network) {
        val active = cm.activeNetwork
        if (active == null || active == network) {
          emitNetworkStatus(events, "offline")
        } else {
          val caps = cm.getNetworkCapabilities(active) ?: return
          emitNetworkStatus(events, classifyNetworkCapabilities(caps))
        }
      }

      override fun onUnavailable() {
        emitNetworkStatus(events, "offline")
      }
    }
    try {
      cm.registerDefaultNetworkCallback(callback)
      networkCallback = callback
      val active = cm.activeNetwork
      if (active == null) {
        emitNetworkStatus(events, "offline")
      } else {
        val caps = cm.getNetworkCapabilities(active)
        if (caps != null) {
          emitNetworkStatus(events, classifyNetworkCapabilities(caps))
        }
      }
    } catch (e: Exception) {
      networkCallback = null
      mainHandler.post {
        if (networkStatusSink === events) {
          events.error("NETWORK_STATUS_ERROR", e.message, null)
        }
      }
    }
  }

  override fun onCancel(arguments: Any?) {
    cleanup()
  }

  private fun cleanup() {
    networkStatusSink = null
    unregisterNetworkCallback()
  }

  private fun unregisterNetworkCallback() {
    val cb = networkCallback ?: return
    networkCallback = null
    val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    try {
      cm?.unregisterNetworkCallback(cb)
    } catch (_: Exception) {
    }
  }

  private fun emitNetworkStatus(sink: EventChannel.EventSink, status: String) {
    mainHandler.post {
      if (networkStatusSink === sink) {
        sink.success(status)
      }
    }
  }

  private fun classifyNetworkCapabilities(caps: NetworkCapabilities): String {
    if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
      return "offline"
    }
    // Treat cellular and metered Wi-Fi (e.g. tethering) as metered.
    // Data Saver (restrictBackgroundStatus) is intentionally ignored.
    val isMetered =
      caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
        !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    return if (isMetered) "metered" else "unmetered"
  }
}

class MainActivity : AudioServiceActivity() {
  companion object {
    private const val DEFAULT_ALIAS = ".MainActivityDefault"
    private val LEGACY_DEFAULT_ALIASES: Set<String> = setOf(
      ".IconAlias_ytm_sunset",
    )
    private val ALTERNATE_ICON_ALIASES: Map<String, String> = mapOf(
      "kotone_ytm_rose" to ".IconAlias_ytm_rose",
      "kotone_ytm_sakura" to ".IconAlias_ytm_sakura",
      "kotone_ytm_amber" to ".IconAlias_ytm_amber",
      "kotone_ytm_lime" to ".IconAlias_ytm_lime",
      "kotone_ytm_emerald" to ".IconAlias_ytm_emerald",
      "kotone_ytm_mint" to ".IconAlias_ytm_mint",
      "kotone_ytm_ocean" to ".IconAlias_ytm_ocean",
      "kotone_ytm_indigo" to ".IconAlias_ytm_indigo",
      "kotone_ytm_violet" to ".IconAlias_ytm_violet",
      "kotone_ytm_magenta" to ".IconAlias_ytm_magenta",
      "kotone_ytm_mono" to ".IconAlias_ytm_mono",
      "kotone_ytm_ios_sunset" to ".IconAlias_ytm_ios_sunset",
      "kotone_ytm_ios_rose" to ".IconAlias_ytm_ios_rose",
      "kotone_ytm_ios_sakura" to ".IconAlias_ytm_ios_sakura",
      "kotone_ytm_ios_amber" to ".IconAlias_ytm_ios_amber",
      "kotone_ytm_ios_lime" to ".IconAlias_ytm_ios_lime",
      "kotone_ytm_ios_emerald" to ".IconAlias_ytm_ios_emerald",
      "kotone_ytm_ios_mint" to ".IconAlias_ytm_ios_mint",
      "kotone_ytm_ios_ocean" to ".IconAlias_ytm_ios_ocean",
      "kotone_ytm_ios_indigo" to ".IconAlias_ytm_ios_indigo",
      "kotone_ytm_ios_violet" to ".IconAlias_ytm_ios_violet",
      "kotone_ytm_ios_magenta" to ".IconAlias_ytm_ios_magenta",
      "kotone_ytm_ios_mono" to ".IconAlias_ytm_ios_mono",
      "kotone_ytm_flat_sunset" to ".IconAlias_ytm_flat_sunset",
      "kotone_ytm_flat_rose" to ".IconAlias_ytm_flat_rose",
      "kotone_ytm_flat_sakura" to ".IconAlias_ytm_flat_sakura",
      "kotone_ytm_flat_amber" to ".IconAlias_ytm_flat_amber",
      "kotone_ytm_flat_lime" to ".IconAlias_ytm_flat_lime",
      "kotone_ytm_flat_emerald" to ".IconAlias_ytm_flat_emerald",
      "kotone_ytm_flat_mint" to ".IconAlias_ytm_flat_mint",
      "kotone_ytm_flat_ocean" to ".IconAlias_ytm_flat_ocean",
      "kotone_ytm_flat_indigo" to ".IconAlias_ytm_flat_indigo",
      "kotone_ytm_flat_violet" to ".IconAlias_ytm_flat_violet",
      "kotone_ytm_flat_magenta" to ".IconAlias_ytm_flat_magenta",
      "kotone_ytm_flat_mono" to ".IconAlias_ytm_flat_mono",
      "kotone_current_sunset" to ".IconAlias_current_sunset",
      "kotone_current_rose" to ".IconAlias_current_rose",
      "kotone_current_sakura" to ".IconAlias_current_sakura",
      "kotone_current_amber" to ".IconAlias_current_amber",
      "kotone_current_lime" to ".IconAlias_current_lime",
      "kotone_current_emerald" to ".IconAlias_current_emerald",
      "kotone_current_mint" to ".IconAlias_current_mint",
      "kotone_current_ocean" to ".IconAlias_current_ocean",
      "kotone_current_indigo" to ".IconAlias_current_indigo",
      "kotone_current_violet" to ".IconAlias_current_violet",
      "kotone_current_magenta" to ".IconAlias_current_magenta",
      "kotone_current_mono" to ".IconAlias_current_mono",
      "kotone_a_sunset" to ".IconAlias_a_sunset",
      "kotone_a_rose" to ".IconAlias_a_rose",
      "kotone_a_sakura" to ".IconAlias_a_sakura",
      "kotone_a_amber" to ".IconAlias_a_amber",
      "kotone_a_lime" to ".IconAlias_a_lime",
      "kotone_a_emerald" to ".IconAlias_a_emerald",
      "kotone_a_mint" to ".IconAlias_a_mint",
      "kotone_a_ocean" to ".IconAlias_a_ocean",
      "kotone_a_indigo" to ".IconAlias_a_indigo",
      "kotone_a_violet" to ".IconAlias_a_violet",
      "kotone_a_magenta" to ".IconAlias_a_magenta",
      "kotone_a_mono" to ".IconAlias_a_mono",
      "kotone_k3_sunset" to ".IconAlias_k3_sunset",
      "kotone_k3_rose" to ".IconAlias_k3_rose",
      "kotone_k3_sakura" to ".IconAlias_k3_sakura",
      "kotone_k3_amber" to ".IconAlias_k3_amber",
      "kotone_k3_lime" to ".IconAlias_k3_lime",
      "kotone_k3_emerald" to ".IconAlias_k3_emerald",
      "kotone_k3_mint" to ".IconAlias_k3_mint",
      "kotone_k3_ocean" to ".IconAlias_k3_ocean",
      "kotone_k3_indigo" to ".IconAlias_k3_indigo",
      "kotone_k3_violet" to ".IconAlias_k3_violet",
      "kotone_k3_magenta" to ".IconAlias_k3_magenta",
      "kotone_k3_mono" to ".IconAlias_k3_mono",
    )
  }

  private var pendingTvLoginLink: String? = null
  private var tvLoginLinkSink: EventChannel.EventSink? = null

  override fun onCreate(savedInstanceState: Bundle?) {
    captureTvLoginIntent(intent)
    super.onCreate(savedInstanceState)
    DiscordPresenceBridge.onActivityCreated(this)
  }

  override fun onDestroy() {
    DiscordPresenceBridge.onActivityDestroyed(this)
    super.onDestroy()
  }

  override fun onNewIntent(intent: Intent) {
    captureTvLoginIntent(intent)
    super.onNewIntent(intent)
    setIntent(intent)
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
        "isSupported" -> result.success(!isTvDevice())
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

    // 充電・発熱状態（自動省電力用）。thermalLevel は Dart 側の
    // ThermalLevel コード（0=unknown, 1=nominal, 2=fair, 3=serious,
    // 4=critical）に正規化して送る。
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/device_power",
    ).setMethodCallHandler { call, result ->
      if (call.method == "getState") {
        result.success(devicePowerState())
      } else {
        result.notImplemented()
      }
    }
    EventChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/device_power_events",
    ).setStreamHandler(devicePowerStreamHandler)

    if (networkStatusEngines.put(flutterEngine, true) == null) {
      val networkStatusHandler = NetworkStatusStreamHandler(applicationContext)
      flutterEngine.addEngineLifecycleListener(networkStatusHandler)
      EventChannel(
        flutterEngine.dartExecutor.binaryMessenger,
        "ytm_lyrics_ios/network_status_events",
      ).setStreamHandler(networkStatusHandler)
    }

    // Dart cannot clear the card once its engine is gone, so do it natively.
    flutterEngine.addEngineLifecycleListener(discordPresenceEngineListener)
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/discord_presence",
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "isSdkBundled" -> result.success(DiscordPresenceBridge.isSdkBundled())
        "updatePresence" -> {
          val appId = call.argument<String>("appId").orEmpty()
          val name = call.argument<String>("name").orEmpty()
          val details = call.argument<String>("details").orEmpty()
          val state = call.argument<String>("state")
          val largeText = call.argument<String>("largeText")
          val largeImageUrl = call.argument<String>("largeImageUrl")
          val startTimestampMs =
            (call.argument<Number>("startTimestampMs")?.toLong()) ?: 0L
          val endTimestampMs =
            call.argument<Number>("endTimestampMs")?.toLong()
          val statusDisplayType =
            call.argument<String>("statusDisplayType") ?: "details"
          val ok = try {
            DiscordPresenceBridge.updatePresence(
              appId = appId,
              name = name,
              details = details,
              state = state,
              largeText = largeText,
              largeImageUrl = largeImageUrl,
              startTimestampMs = startTimestampMs,
              endTimestampMs = endTimestampMs,
              statusDisplayType = statusDisplayType,
            )
          } catch (_: Throwable) {
            false
          }
          result.success(ok)
        }
        "clearPresence" -> {
          val cleared = try {
            DiscordPresenceBridge.clearPresence()
          } catch (_: Throwable) {
            false
          }
          result.success(cleared)
        }
        else -> result.notImplemented()
      }
    }

    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/tv_platform",
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "isTv" -> result.success(isTvDevice())
        "getDeviceName" -> result.success(resolveSafeDeviceName())
        "takeInitialTvLoginLink" -> {
          val link = pendingTvLoginLink
          pendingTvLoginLink = null
          result.success(link)
        }
        "getUpdateCacheDir" -> {
          try {
            result.success(getUpdateCacheDir().canonicalPath)
          } catch (e: Exception) {
            result.error("UPDATE_DIR_FAILED", e.message, null)
          }
        }
        "canRequestPackageInstalls" -> {
          val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
          } else {
            true
          }
          result.success(allowed)
        }
        "openUnknownAppSourcesSettings" -> {
          result.success(openUnknownAppSourcesSettings())
        }
        "installApk" -> {
          val path = call.argument<String>("path")
          if (path.isNullOrBlank()) {
            result.error("INVALID_PATH", "APK path is required", null)
          } else {
            try {
              installApkFromUpdatesDir(path)
              result.success(true)
            } catch (e: IllegalArgumentException) {
              result.error("INVALID_PATH", e.message, null)
            } catch (e: Exception) {
              result.error("INSTALL_FAILED", e.message, null)
            }
          }
        }
        else -> result.notImplemented()
      }
    }

    EventChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "ytm_lyrics_ios/tv_login_links",
    ).setStreamHandler(object : EventChannel.StreamHandler {
      override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        tvLoginLinkSink = events
        val pending = pendingTvLoginLink
        if (pending != null && events != null) {
          pendingTvLoginLink = null
          runOnUiThread { events.success(pending) }
        }
      }

      override fun onCancel(arguments: Any?) {
        tvLoginLinkSink = null
      }
    })
  }

  private fun isTvDevice(): Boolean {
    val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
    val isTvMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
    val hasLeanback = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    return isTvMode || hasLeanback
  }

  private fun resolveSafeDeviceName(): String {
    val model = Build.MODEL?.trim().orEmpty()
    val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
    val raw = when {
      model.isNotEmpty() && manufacturer.isNotEmpty() &&
        !model.startsWith(manufacturer, ignoreCase = true) -> "$manufacturer $model"
      model.isNotEmpty() -> model
      else -> "Google TV"
    }
    val cleaned = raw.replace(Regex("[\\r\\n\\t]+"), " ").trim()
    return if (cleaned.length > 48) cleaned.substring(0, 48) else cleaned
  }

  private fun captureTvLoginIntent(intent: Intent?) {
    val uri = intent?.data ?: return
    val isTvLoginUri = uri.scheme == "kotone" &&
      uri.host == "app" &&
      uri.path == "/tv-login"
    if (!isTvLoginUri) return
    // Strip the URI so FlutterActivity does not treat it as a navigation route.
    intent.data = null
    if (isTvDevice()) return
    val link = uri.toString()
    val sink = tvLoginLinkSink
    if (sink != null) {
      runOnUiThread { sink.success(link) }
    } else {
      pendingTvLoginLink = link
    }
  }

  private fun getUpdateCacheDir(): File {
    val dir = File(cacheDir, "tv_updates")
    if (!dir.exists()) {
      dir.mkdirs()
    }
    return dir
  }

  private fun openUnknownAppSourcesSettings(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
    return try {
      val intent = Intent(
        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
        Uri.parse("package:$packageName"),
      ).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      }
      startActivity(intent)
      true
    } catch (_: Exception) {
      false
    }
  }

  private fun installApkFromUpdatesDir(rawPath: String) {
    val updatesDir = getUpdateCacheDir().canonicalFile
    val apkFile = File(rawPath).canonicalFile
    val expectedPrefix = updatesDir.path + File.separator
    if (!apkFile.path.startsWith(expectedPrefix) ||
      !apkFile.isFile ||
      !apkFile.name.endsWith(".apk")
    ) {
      throw IllegalArgumentException("APK path must be inside tv_updates cache directory")
    }
    val uri = FileProvider.getUriForFile(
      this,
      "$packageName.tv_update_fileprovider",
      apkFile,
    )
    val installIntent = Intent(Intent.ACTION_VIEW).apply {
      setDataAndType(uri, "application/vnd.android.package-archive")
      addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    startActivity(installIntent)
  }

  private var powerEventSink: EventChannel.EventSink? = null
  private var powerReceiver: BroadcastReceiver? = null
  private var thermalListener: PowerManager.OnThermalStatusChangedListener? = null

  private val devicePowerStreamHandler = object : EventChannel.StreamHandler {
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
      powerEventSink = events
      val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
          emitDevicePowerState()
        }
      }
      powerReceiver = receiver
      registerReceiver(
        receiver,
        IntentFilter().apply {
          addAction(Intent.ACTION_POWER_CONNECTED)
          addAction(Intent.ACTION_POWER_DISCONNECTED)
          addAction(Intent.ACTION_BATTERY_CHANGED)
        },
      )
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        val powerManager = getSystemService(PowerManager::class.java)
        val listener = PowerManager.OnThermalStatusChangedListener {
          emitDevicePowerState()
        }
        thermalListener = listener
        powerManager?.addThermalStatusListener(mainExecutor, listener)
      }
      emitDevicePowerState()
    }

    override fun onCancel(arguments: Any?) {
      powerEventSink = null
      powerReceiver?.let {
        try {
          unregisterReceiver(it)
        } catch (_: IllegalArgumentException) {
        }
      }
      powerReceiver = null
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        thermalListener?.let {
          getSystemService(PowerManager::class.java)
            ?.removeThermalStatusListener(it)
        }
      }
      thermalListener = null
    }
  }

  private fun emitDevicePowerState() {
    val sink = powerEventSink ?: return
    runOnUiThread { sink.success(devicePowerState()) }
  }

  private fun devicePowerState(): Map<String, Any?> {
    val batteryIntent = registerReceiver(
      null,
      IntentFilter(Intent.ACTION_BATTERY_CHANGED),
    )
    val plugged = batteryIntent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
    val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
    val charging = plugged != 0 ||
      status == BatteryManager.BATTERY_STATUS_CHARGING ||
      status == BatteryManager.BATTERY_STATUS_FULL
    val thermalLevel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      when (getSystemService(PowerManager::class.java)?.currentThermalStatus) {
        PowerManager.THERMAL_STATUS_NONE -> 1
        PowerManager.THERMAL_STATUS_LIGHT,
        PowerManager.THERMAL_STATUS_MODERATE -> 2
        PowerManager.THERMAL_STATUS_SEVERE -> 3
        PowerManager.THERMAL_STATUS_CRITICAL,
        PowerManager.THERMAL_STATUS_EMERGENCY,
        PowerManager.THERMAL_STATUS_SHUTDOWN -> 4
        else -> 0
      }
    } else {
      // API 28 以下は thermal status を取得できないため unknown。
      // Dart 側は自動省電力を働かせず常時対策のみになる。
      0
    }
    return mapOf("charging" to charging, "thermalLevel" to thermalLevel)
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
    val allAliases = listOf(DEFAULT_ALIAS) + ALTERNATE_ICON_ALIASES.values + LEGACY_DEFAULT_ALIASES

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
