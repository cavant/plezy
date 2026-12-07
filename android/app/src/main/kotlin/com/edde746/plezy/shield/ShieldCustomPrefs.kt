package com.edde746.plezy.shield

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Persisted settings and MPV tuning generator for NVIDIA Shield TV (3 GB RAM)
 * and Android TV devices, defaulting OFF on higher-RAM phones/tablets.
 *
 * All preferences live in dedicated SharedPreferences (`plezy_shield_custom`)
 * so upstream `AppSettings` and `DeviceSettings` schemas remain 100% untouched.
 */
object ShieldCustomPrefs {
  internal const val PREFS_NAME = "plezy_shield_custom"

  internal const val KEY_SHIELD_OPT_ENABLED = "shield_optimization_enabled"
  internal const val KEY_MPV_QUEUE_ENABLED = "shield_mpv_queue_tuning_enabled"
  internal const val KEY_DEMUXER_BUDGET_MB = "shield_demuxer_budget_mb"
  internal const val KEY_SHADER_BYPASS_ENABLED = "shield_shader_bypass_enabled"
  internal const val KEY_AUTO_RAM_TRIM_ENABLED = "shield_auto_ram_trim_enabled"
  internal const val KEY_HA_ENABLED = "ha_webhook_enabled"
  internal const val KEY_HA_URL = "ha_webhook_url"

  const val DEFAULT_HA_WEBHOOK_URL = "http://192.168.1.114/api/webhook/plezy_playback"
  const val DEMUXER_MB_STRICT = 48
  const val DEMUXER_MB_REMUX = 64

  private var initialized = false

  var shieldOptimizationEnabled by mutableStateOf(false)
    private set
  var mpvQueueTuningEnabled by mutableStateOf(true)
    private set
  var demuxerBudgetMb by mutableIntStateOf(DEMUXER_MB_REMUX)
    private set
  var shaderBypassEnabled by mutableStateOf(true)
    private set
  var autoRamTrimEnabled by mutableStateOf(true)
    private set
  var homeAssistantEnabled by mutableStateOf(false)
    private set
  var homeAssistantWebhookUrl by mutableStateOf(DEFAULT_HA_WEBHOOK_URL)
    private set

  private fun prefs(context: Context): SharedPreferences =
    context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

  @Synchronized
  fun ensureInitialized(context: Context, isTv: Boolean) {
    if (initialized) return
    val p = prefs(context)
    shieldOptimizationEnabled = p.getBoolean(KEY_SHIELD_OPT_ENABLED, isTv)
    mpvQueueTuningEnabled = p.getBoolean(KEY_MPV_QUEUE_ENABLED, true)
    demuxerBudgetMb = normalizeDemuxerMb(p.getInt(KEY_DEMUXER_BUDGET_MB, DEMUXER_MB_REMUX))
    shaderBypassEnabled = p.getBoolean(KEY_SHADER_BYPASS_ENABLED, true)
    autoRamTrimEnabled = p.getBoolean(KEY_AUTO_RAM_TRIM_ENABLED, true)
    homeAssistantEnabled = p.getBoolean(KEY_HA_ENABLED, isTv)
    homeAssistantWebhookUrl = p.getString(KEY_HA_URL, DEFAULT_HA_WEBHOOK_URL) ?: DEFAULT_HA_WEBHOOK_URL
    initialized = true
  }

  fun isShieldOptimizationEnabled(context: Context, isTv: Boolean): Boolean {
    ensureInitialized(context, isTv)
    return shieldOptimizationEnabled
  }

  fun isHomeAssistantEnabled(context: Context, isTv: Boolean): Boolean {
    ensureInitialized(context, isTv)
    return homeAssistantEnabled
  }

  fun setShieldOptimizationEnabled(context: Context, isTv: Boolean, enabled: Boolean) {
    ensureInitialized(context, isTv)
    shieldOptimizationEnabled = enabled
    prefs(context).edit().putBoolean(KEY_SHIELD_OPT_ENABLED, enabled).apply()
  }

  fun setMpvQueueTuningEnabled(context: Context, isTv: Boolean, enabled: Boolean) {
    ensureInitialized(context, isTv)
    mpvQueueTuningEnabled = enabled
    prefs(context).edit().putBoolean(KEY_MPV_QUEUE_ENABLED, enabled).apply()
  }

  fun setDemuxerBudgetMb(context: Context, isTv: Boolean, budgetMb: Int) {
    ensureInitialized(context, isTv)
    val normalized = normalizeDemuxerMb(budgetMb)
    demuxerBudgetMb = normalized
    prefs(context).edit().putInt(KEY_DEMUXER_BUDGET_MB, normalized).apply()
  }

  fun setShaderBypassEnabled(context: Context, isTv: Boolean, enabled: Boolean) {
    ensureInitialized(context, isTv)
    shaderBypassEnabled = enabled
    prefs(context).edit().putBoolean(KEY_SHADER_BYPASS_ENABLED, enabled).apply()
  }

  fun setAutoRamTrimEnabled(context: Context, isTv: Boolean, enabled: Boolean) {
    ensureInitialized(context, isTv)
    autoRamTrimEnabled = enabled
    prefs(context).edit().putBoolean(KEY_AUTO_RAM_TRIM_ENABLED, enabled).apply()
  }

  fun setHomeAssistantEnabled(context: Context, isTv: Boolean, enabled: Boolean) {
    ensureInitialized(context, isTv)
    homeAssistantEnabled = enabled
    prefs(context).edit().putBoolean(KEY_HA_ENABLED, enabled).apply()
  }

  fun setHomeAssistantWebhookUrl(context: Context, isTv: Boolean, url: String) {
    ensureInitialized(context, isTv)
    val normalized = AndroidHomeAssistantSync.normalizeWebhookUrl(url).ifEmpty { DEFAULT_HA_WEBHOOK_URL }
    homeAssistantWebhookUrl = normalized
    prefs(context).edit().putString(KEY_HA_URL, normalized).apply()
  }

  /**
   * Returns extra libmpv init/load options for [MpvPlayerEngine] based on active
   * Shield toggles, or an empty map when disabled (leaving phones/tablets untouched).
   */
  fun buildMpvOptions(context: Context, isTv: Boolean): Map<String, String> {
    ensureInitialized(context, isTv)
    return buildMpvOptions(
      shieldEnabled = shieldOptimizationEnabled,
      mpvQueueEnabled = mpvQueueTuningEnabled,
      shaderBypassEnabled = shaderBypassEnabled,
      demuxerBudgetMb = demuxerBudgetMb,
    )
  }

  internal fun buildMpvOptions(
    shieldEnabled: Boolean,
    mpvQueueEnabled: Boolean,
    shaderBypassEnabled: Boolean,
    demuxerBudgetMb: Int,
  ): Map<String, String> {
    if (!shieldEnabled) return emptyMap()
    val options = linkedMapOf<String, String>()
    if (mpvQueueEnabled) {
      val budgetMb = normalizeDemuxerMb(demuxerBudgetMb)
      options["vd-queue-enable"] = "yes"
      options["vd-queue-max-samples"] = "3"
      options["vd-queue-max-secs"] = "0.15"
      options["vd-queue-max-bytes"] = "16MiB"
      options["demuxer-max-bytes"] = "${budgetMb}MiB"
      options["demuxer-max-back-bytes"] = "16MiB"
      options["stream-buffer-size"] = "16777216"
      // Mitigates initial A/V stutter on network streams (upstream #3133)
      options["cache-pause-initial"] = "yes"
      options["cache-pause-wait"] = "1"
    }
    if (shaderBypassEnabled) {
      // Keeps vo=mediacodec direct hardware overlay for 10-bit DoVi/HDR10
      options["glsl-shaders"] = ""
    }
    return options
  }

  private fun normalizeDemuxerMb(value: Int): Int =
    if (value <= DEMUXER_MB_STRICT) DEMUXER_MB_STRICT else DEMUXER_MB_REMUX
}
