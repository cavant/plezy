package com.edde746.plezy.shared

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ShieldMemoryOptimizerTest {

  @Test
  fun protectsCoreSystemAndNvidiaPrefixes() {
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("android"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.android.systemui"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.nvidia.shield.remote"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.nvidia.tegra.service"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.google.android.tvlauncher"))
  }

  @Test
  fun protectsWhitelistedUserUtilitiesAndDynamicSet() {
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.spocky.projengmenu"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("flar2.homebutton"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("com.audiobookshelf.app"))
    assertTrue(ShieldMemoryOptimizer.isPackageProtected("org.courville.nova"))
    assertTrue(
      ShieldMemoryOptimizer.isPackageProtected(
        "com.custom.launcher",
        extraProtected = setOf("com.custom.launcher")
      )
    )
  }

  @Test
  fun allowsTrimmingDormantStreamingApps() {
    assertFalse(ShieldMemoryOptimizer.isPackageProtected("com.netflix.ninja"))
    assertFalse(ShieldMemoryOptimizer.isPackageProtected("com.disney.disneyplus"))
    assertFalse(ShieldMemoryOptimizer.isPackageProtected("org.xbmc.kodi"))
  }
}
