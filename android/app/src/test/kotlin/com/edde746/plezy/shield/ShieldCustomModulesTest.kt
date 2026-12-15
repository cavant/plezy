package com.edde746.plezy.shield

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShieldCustomModulesTest {

  @Test
  fun shieldMpvOptionsReturnEmptyWhenDisabledAndRespectSubToggles() {
    assertTrue(
      ShieldCustomPrefs.buildMpvOptions(
        shieldEnabled = false,
        mpvQueueEnabled = true,
        shaderBypassEnabled = true,
        demuxerBudgetMb = 64,
      ).isEmpty(),
    )

    val remux = ShieldCustomPrefs.buildMpvOptions(
      shieldEnabled = true,
      mpvQueueEnabled = true,
      shaderBypassEnabled = true,
      demuxerBudgetMb = 64,
    )
    assertEquals("3", remux["vd-queue-max-samples"])
    assertEquals("64MiB", remux["demuxer-max-bytes"])
    assertEquals("yes", remux["cache-pause-initial"])
    assertEquals("1", remux["cache-pause-wait"])
    assertEquals("", remux["glsl-shaders"])

    val strictNoBypass = ShieldCustomPrefs.buildMpvOptions(
      shieldEnabled = true,
      mpvQueueEnabled = true,
      shaderBypassEnabled = false,
      demuxerBudgetMb = 48,
    )
    assertEquals("48MiB", strictNoBypass["demuxer-max-bytes"])
    assertFalse("glsl-shaders" in strictNoBypass)
  }

  @Test
  fun memoryOptimizerProtectsSystemAndUserEssentials() {
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("android"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.android.systemui"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.nvidia.shield.remote"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.nvidia.tegra.service"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.spocky.projengmenu"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("flar2.homebutton"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.audiobookshelf.app"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("org.courville.nova"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.custom.launcher", setOf("com.custom.launcher")))

    assertFalse(ShieldMemoryOptimizer.isPackageProtected("com.netflix.ninja"))
    assertFalse(ShieldMemoryOptimizer.isPackageProtected("com.disney.disneyplus"))
    assertFalse(ShieldMemoryOptimizer.isPackageProtected("org.xbmc.kodi"))
  }

  @Test
  fun homeAssistantDeduplicatesSteadyStateTicksAndNormalizesUrl() {
    AndroidHomeAssistantSync.resetDeduplication()
    assertTrue(AndroidHomeAssistantSync.shouldDispatchEvent("playing", "plex:101"))
    assertFalse(AndroidHomeAssistantSync.shouldDispatchEvent("playing", "plex:101"))
    assertTrue(AndroidHomeAssistantSync.shouldDispatchEvent("paused", "plex:101"))
    assertFalse(AndroidHomeAssistantSync.shouldDispatchEvent("paused", "plex:101"))
    assertTrue(AndroidHomeAssistantSync.shouldDispatchEvent("playing", "plex:101"))
    assertTrue(AndroidHomeAssistantSync.shouldDispatchEvent("playing", "plex:102"))

    assertEquals(
      "http://192.168.1.114/api/webhook/plezy_playback",
      AndroidHomeAssistantSync.normalizeWebhookUrl("  http://192.168.1.114:8123/api/webhook/plezy_playback  "),
    )
    assertEquals("", AndroidHomeAssistantSync.normalizeWebhookUrl("   "))
  }

  @Test
  fun forkOtaOrdersBetasShieldPatchesAndStableReleasesCleanly() {
    assertTrue(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.6", "3.0.0-beta.5"))
    assertTrue(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.5-shield.1", "3.0.0-beta.5"))
    assertTrue(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.5-shield.2", "3.0.0-beta.5-shield.1"))
    assertTrue(AndroidForkInstallerUpdater.isNewerVersion("3.0.0", "3.0.0-beta.9"))
    assertFalse(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.5", "3.0.0-beta.5"))
    assertFalse(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.5", "3.0.0-beta.5-shield.1"))
    assertFalse(AndroidForkInstallerUpdater.isNewerVersion("3.0.0-beta.5", "3.0.0"))

    val manifest = """
      e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  plezy-arm64-v8a.apk
      0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef *plezy-armeabi-v7a.apk
    """.trimIndent()
    assertEquals(
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      AndroidForkInstallerUpdater.parseExpectedSha256(manifest, "plezy-arm64-v8a.apk"),
    )
    assertNull(AndroidForkInstallerUpdater.parseExpectedSha256(manifest, "plezy-x86_64.apk"))
  }

  @Test
  fun temporaryMpvOptionsOverlayAndAlwaysRestoreEvenOnFailure() {
    var current = mapOf("ao" to "null", "demuxer-max-bytes" to "32MiB")
    var observedDuringCall: Map<String, String> = emptyMap()

    val result = ShieldAndroidPlatform.withTemporaryMpvOptions(
      getOptions = { current },
      setOptions = { current = it },
      extraOptions = mapOf("demuxer-max-bytes" to "64MiB", "vd-queue-enable" to "yes"),
    ) {
      observedDuringCall = current
      "ok"
    }

    assertEquals("ok", result)
    assertEquals("null", observedDuringCall["ao"])
    assertEquals("64MiB", observedDuringCall["demuxer-max-bytes"])
    assertEquals("yes", observedDuringCall["vd-queue-enable"])
    assertEquals(mapOf("ao" to "null", "demuxer-max-bytes" to "32MiB"), current)

    var threw = false
    try {
      ShieldAndroidPlatform.withTemporaryMpvOptions(
        getOptions = { current },
        setOptions = { current = it },
        extraOptions = mapOf("glsl-shaders" to ""),
      ) {
        assertEquals("", current["glsl-shaders"])
        throw IllegalStateException("boom")
      }
    } catch (_: IllegalStateException) {
      threw = true
    }

    assertTrue(threw)
    assertEquals(mapOf("ao" to "null", "demuxer-max-bytes" to "32MiB"), current)
  }
}
