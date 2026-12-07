package com.edde746.plezy.shield

import android.content.Context
import android.util.Log
import com.edde746.plezy.playback.report.HomeAssistantPlaybackEvent
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.concurrent.Executors

/**
 * Zero-latency smart home webhook bridge for Home Assistant automations.
 *
 * Deduplicates by `(state, mediaKey)` so periodic 10-second progress ticks never
 * re-trigger lights or soundbar automations, defaults ON on Android TV and OFF
 * on phones, and reports the actual device label.
 */
object AndroidHomeAssistantSync {
  private const val TAG = "AndroidHomeAssistantSync"
  private const val EVENT_TIMEOUT_MS = 1500
  private const val TEST_PING_TIMEOUT_MS = 3000

  private val executor = Executors.newSingleThreadExecutor { runnable ->
    Thread(runnable, "plezy-ha-webhook").apply { isDaemon = true }
  }

  private var lastReportedState: String? = null
  private var lastReportedMediaKey: String? = null

  @Synchronized
  internal fun shouldDispatchEvent(state: String, mediaKey: String): Boolean {
    val isStateChange = lastReportedState != state
    val isMediaChange = lastReportedMediaKey != mediaKey
    if (!isStateChange && !isMediaChange) return false
    lastReportedState = state
    lastReportedMediaKey = mediaKey
    return true
  }

  @Synchronized
  internal fun resetDeduplication() {
    lastReportedState = null
    lastReportedMediaKey = null
  }

  internal fun normalizeWebhookUrl(url: String): String {
    var trimmed = url.trim()
    if (trimmed.isEmpty()) return ""
    if (trimmed.contains("192.168.1.114:8123")) {
      trimmed = trimmed.replaceFirst("192.168.1.114:8123", "192.168.1.114")
    }
    return trimmed
  }

  private fun resolveDeviceLabel(context: Context, isTv: Boolean): String {
    val info = ShieldMemoryOptimizer.collectDeviceInfo(context)
    val manufacturer = info.manufacturer.uppercase()
    val model = info.model.trim()
    if (manufacturer.contains("NVIDIA") || (isTv && model.uppercase().contains("SHIELD"))) {
      return "NVIDIA Shield TV"
    }
    if (model.isNotEmpty()) return model
    return if (isTv) "Android TV" else "Android"
  }

  fun reportEvent(context: Context, isTv: Boolean, event: HomeAssistantPlaybackEvent) {
    if (!shouldDispatchEvent(event.state, event.mediaKey)) return

    val appContext = context.applicationContext
    if (event.state == "playing" &&
      ShieldCustomPrefs.isShieldOptimizationEnabled(appContext, isTv) &&
      ShieldCustomPrefs.autoRamTrimEnabled
    ) {
      ShieldMemoryOptimizer.trimBackgroundProcessesAsync(appContext)
    }

    if (!ShieldCustomPrefs.isHomeAssistantEnabled(appContext, isTv)) return
    val url = normalizeWebhookUrl(ShieldCustomPrefs.homeAssistantWebhookUrl)
    if (url.isEmpty()) return

    val progressPercent = if (event.durationMs > 0L) {
      ((event.positionMs.toDouble() / event.durationMs.toDouble()) * 1000.0).toLong() / 10.0
    } else {
      0.0
    }

    val payload = JSONObject().apply {
      put("event", event.state)
      put("title", event.title ?: JSONObject.NULL)
      put("series", event.series ?: JSONObject.NULL)
      put("season", event.season ?: JSONObject.NULL)
      put("episode", event.episode ?: JSONObject.NULL)
      put("year", event.year ?: JSONObject.NULL)
      put("type", event.mediaType)
      put("position_ms", event.positionMs)
      put("duration_ms", event.durationMs)
      put("progress_percent", progressPercent)
      put("player", "mpv")
      put("device", resolveDeviceLabel(appContext, isTv))
      put("timestamp", Instant.now().toString())
    }.toString()

    executor.execute {
      postJson(url, payload, EVENT_TIMEOUT_MS)
    }
  }

  fun sendTestPing(context: Context, isTv: Boolean): Boolean {
    ShieldCustomPrefs.ensureInitialized(context, isTv)
    val url = normalizeWebhookUrl(ShieldCustomPrefs.homeAssistantWebhookUrl)
    if (url.isEmpty()) return false

    val payload = JSONObject().apply {
      put("event", "test_ping")
      put("title", "Plezy Test Ping")
      put("device", resolveDeviceLabel(context, isTv))
      put("timestamp", Instant.now().toString())
    }.toString()

    return postJson(url, payload, TEST_PING_TIMEOUT_MS)
  }

  private fun postJson(urlString: String, body: String, timeoutMs: Int): Boolean {
    var conn: HttpURLConnection? = null
    return try {
      conn = (URL(urlString).openConnection() as HttpURLConnection).apply {
        requestMethod = "POST"
        connectTimeout = timeoutMs
        readTimeout = timeoutMs
        doOutput = true
        setRequestProperty("Content-Type", "application/json")
      }
      conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
      val code = conn.responseCode
      Log.d(TAG, "Webhook response HTTP $code")
      code in 200..299
    } catch (t: Throwable) {
      Log.d(TAG, "Webhook dispatch failed: ${t.message}")
      false
    } finally {
      conn?.disconnect()
    }
  }
}
