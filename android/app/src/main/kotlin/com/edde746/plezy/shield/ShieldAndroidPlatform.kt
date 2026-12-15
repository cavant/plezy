package com.edde746.plezy.shield

import android.app.ActivityManager
import android.content.Context
import android.os.Process
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.edde746.plezy.AndroidPlatform
import com.edde746.plezy.BuildConfig
import com.edde746.plezy.app.PlatformPlayback
import com.edde746.plezy.data.settings.DeviceSettings
import com.edde746.plezy.playback.report.HomeAssistantSyncBridge
import com.edde746.plezy.ui.app.PlezyPlatform
import com.edde746.plezy.ui.updates.PlatformUpdates
import com.edde746.plezy.updates.Installation
import dev.edde746.mpv.engine.PlayerEngine

/**
 * Isolated fork decorator around upstream [AndroidPlatform] using Kotlin interface delegation
 * (`PlezyPlatform by delegate`).
 *
 * Carrying all Plezy-Shield overrides (3 GB Shield TV hardware tier, Morphe-signed OTA updater,
 * Home Assistant bridge wiring, custom Settings section, and per-playback MPV/RAM tuning) in a
 * decorator leaves upstream [AndroidPlatform.kt] 100% unmodified — eliminating both merge conflicts
 * and Kotlin `open class` incompatibilities (`private set` properties) across upstream updates.
 */
internal class ShieldAndroidPlatform(
    context: Context,
    private val delegate: AndroidPlatform,
) : PlezyPlatform by delegate {
    private val appContext: Context = context.applicationContext

    init {
        ShieldCustomPrefs.ensureInitialized(appContext, delegate.isTelevision)
        HomeAssistantSyncBridge.listener = { event ->
            AndroidHomeAssistantSync.reportEvent(appContext, delegate.isTelevision, event)
        }
    }

    override val lowEndHardware: Boolean by lazy {
        if (ShieldCustomPrefs.isShieldOptimizationEnabled(appContext, delegate.isTelevision)) {
            val activities = appContext.getSystemService(ActivityManager::class.java)
            val memory = ActivityManager.MemoryInfo().also(activities::getMemoryInfo)
            activities.isLowRamDevice || !Process.is64Bit() || memory.totalMem <= SHIELD_LOW_END_MEMORY_BYTES
        } else {
            delegate.lowEndHardware
        }
    }

    /**
     * In-app Morphe-signed APK OTA updater for sideloaded release builds; none in debug/store builds.
     */
    override val updates: PlatformUpdates? by lazy {
        if (BuildConfig.BUILD_TYPE == "release" && BuildConfig.BUILD_FLAVOR == "SIDELOADED") {
            PlatformUpdates(
                Installation.AndroidOta,
                AndroidForkInstallerUpdater(appContext, { delegate.activity }, BuildConfig.VERSION_NAME),
            )
        } else {
            null
        }
    }

    /**
     * Explicit override required with Kotlin `by delegate` so [installation] reads our overridden
     * [updates] (`Installation.AndroidOta`) instead of `delegate.updates` (`Installation.Other`).
     */
    override val installation: Installation? get() = updates?.installation

    @Composable
    override fun VideoSurface(engine: PlayerEngine, modifier: Modifier) =
        delegate.VideoSurface(engine, modifier)

    @Composable
    override fun AppIconPreview(id: String, modifier: Modifier) =
        delegate.AppIconPreview(id, modifier)

    @Composable
    override fun CustomSettingsSection(onMessage: (text: String, error: Boolean) -> Unit) {
        ShieldCustomSettingsSection(appContext, delegate.isTelevision, onMessage)
    }

    override fun createPlayback(settings: DeviceSettings): PlatformPlayback {
        if (ShieldCustomPrefs.isShieldOptimizationEnabled(appContext, delegate.isTelevision) &&
            ShieldCustomPrefs.autoRamTrimEnabled
        ) {
            ShieldMemoryOptimizer.trimBackgroundProcessesAsync(appContext)
        }
        val shieldOptions = ShieldCustomPrefs.buildMpvOptions(appContext, delegate.isTelevision)
        return withTemporaryMpvOptions(
            getOptions = { delegate.mpvOptions },
            setOptions = { delegate.mpvOptions = it },
            extraOptions = shieldOptions,
        ) {
            delegate.createPlayback(settings)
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
