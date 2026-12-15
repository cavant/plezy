package com.edde746.plezy.shield

import android.app.ActivityManager
import android.content.Context
import android.os.Process
import androidx.compose.runtime.Composable
import com.edde746.plezy.AndroidPlatform
import com.edde746.plezy.BuildConfig
import com.edde746.plezy.app.PlatformPlayback
import com.edde746.plezy.data.settings.DeviceSettings
import com.edde746.plezy.downloads.android.AndroidDownloads
import com.edde746.plezy.playback.report.HomeAssistantSyncBridge
import com.edde746.plezy.ui.updates.PlatformUpdates
import com.edde746.plezy.updates.Installation

/**
 * Isolated fork subclass of [AndroidPlatform] carrying all Plezy-Shield customizations
 * (3 GB Shield TV hardware tier, Morphe-signed OTA updater, Home Assistant bridge wiring,
 * custom Settings section, and per-playback MPV/RAM tuning).
 *
 * Keeping these overrides in a subclass leaves upstream [AndroidPlatform] untouched apart
 * from `internal open class`, eliminating merge conflicts when upstream refactors playback
 * engine wiring, accessibility listeners, or platform setup.
 */
internal class ShieldAndroidPlatform(
    context: Context,
    downloads: AndroidDownloads,
) : AndroidPlatform(context, downloads) {
    private val appContext: Context = context.applicationContext

    init {
        ShieldCustomPrefs.ensureInitialized(appContext, isTelevision)
        HomeAssistantSyncBridge.listener = { event ->
            AndroidHomeAssistantSync.reportEvent(appContext, isTelevision, event)
        }
    }

    override val lowEndHardware: Boolean by lazy {
        if (ShieldCustomPrefs.isShieldOptimizationEnabled(appContext, isTelevision)) {
            val activities = appContext.getSystemService(ActivityManager::class.java)
            val memory = ActivityManager.MemoryInfo().also(activities::getMemoryInfo)
            activities.isLowRamDevice || !Process.is64Bit() || memory.totalMem <= SHIELD_LOW_END_MEMORY_BYTES
        } else {
            super.lowEndHardware
        }
    }

    /**
     * In-app Morphe-signed APK OTA updater for sideloaded release builds; none in debug/store builds.
     */
    override val updates: PlatformUpdates? by lazy {
        if (BuildConfig.BUILD_TYPE == "release" && BuildConfig.BUILD_FLAVOR == "SIDELOADED") {
            PlatformUpdates(
                Installation.AndroidOta,
                AndroidForkInstallerUpdater(appContext, { activity }, BuildConfig.VERSION_NAME),
            )
        } else {
            null
        }
    }

    @Composable
    override fun CustomSettingsSection(onMessage: (text: String, error: Boolean) -> Unit) {
        ShieldCustomSettingsSection(appContext, isTelevision, onMessage)
    }

    override fun createPlayback(settings: DeviceSettings): PlatformPlayback {
        if (ShieldCustomPrefs.isShieldOptimizationEnabled(appContext, isTelevision) &&
            ShieldCustomPrefs.autoRamTrimEnabled
        ) {
            ShieldMemoryOptimizer.trimBackgroundProcessesAsync(appContext)
        }
        val shieldOptions = ShieldCustomPrefs.buildMpvOptions(appContext, isTelevision)
        return withTemporaryMpvOptions(
            getOptions = { mpvOptions },
            setOptions = { mpvOptions = it },
            extraOptions = shieldOptions,
        ) {
            super.createPlayback(settings)
        }
    }

    internal companion object {
        /** Shield-specific memory ceiling (3200 MiB) applied only when Shield optimization is enabled. */
        const val SHIELD_LOW_END_MEMORY_BYTES = 3200L * 1024 * 1024

        /**
         * Temporarily overlays [extraOptions] onto [AndroidPlatform.mpvOptions] for the duration of
         * [block] (e.g. [AndroidPlatform.createPlayback]) and restores the prior map in `finally`,
         * so music playback and subsequent calls never inherit video-only Shield options.
         */
        internal inline fun <T> withTemporaryMpvOptions(
            getOptions: () -> Map<String, String>,
            setOptions: (Map<String, String>) -> Unit,
            extraOptions: Map<String, String>,
            block: () -> T,
        ): T {
            if (extraOptions.isEmpty()) return block()
            val previous = getOptions()
            setOptions(previous + extraOptions)
            return try {
                block()
            } finally {
                setOptions(previous)
            }
        }
    }
}
