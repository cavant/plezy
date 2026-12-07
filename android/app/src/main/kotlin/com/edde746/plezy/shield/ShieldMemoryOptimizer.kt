package com.edde746.plezy.shield

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import java.util.concurrent.Executors

/**
 * Background process memory trimmer and device capability reporter tailored for
 * NVIDIA Shield TV (3 GB RAM) and low-memory Android TV environments while
 * staying inert on higher-RAM phones/tablets.
 */
object ShieldMemoryOptimizer {
  private const val TAG = "ShieldMemoryOptimizer"
  private val trimExecutor = Executors.newSingleThreadExecutor { runnable ->
    Thread(runnable, "plezy-shield-ram-trim").apply { isDaemon = true }
  }

  // Core system and OS shells that must never be touched
  private val PROTECTED_PACKAGE_PREFIXES = setOf(
    "android",
    "com.android.systemui",
    "com.google.android.leanbacklauncher",
    "com.google.android.tvlauncher",
    "com.google.android.apps.tv.launcherx",
    "com.google.android.katniss",
    "com.google.android.tts",
    "com.google.android.inputmethod.latin",
    "com.nvidia.shield",
    "com.nvidia.tegra",
  )

  // Essential user utilities strictly whitelisted from background termination
  private val PROTECTED_EXACT_PACKAGES = setOf(
    "com.spocky.projengmenu",          // Projectivy Launcher
    "com.spocky.projengmenu.launcher", // Projectivy Launcher variant
    "flar2.homebutton",                // Button Remapper
    "com.audiobookshelf.app",          // Audiobookshelf
    "org.courville.nova",              // Nova Video Player
  )

  // Common high-memory background streaming apps on Android TV
  private val KNOWN_BACKGROUND_STREAMING_TARGETS = listOf(
    "com.netflix.ninja",
    "com.amazon.amazonvideo.livingroom",
    "com.disney.disneyplus",
    "tv.twitch.android.app",
    "com.sling",
    "com.tubitv",
    "com.peacocktv.peacockandroid",
    "com.hbo.hbonow",
    "com.wbd.stream",
    "com.apple.atve.androidtv.appletv",
    "com.google.android.youtube.tv",
    "com.plexapp.android",
    "org.xbmc.kodi",
    "com.spotify.tv.android",
    "com.hulu.livingroomplus",
    "com.paramountplus.intl",
    "com.plutotv.android",
  )

  data class DeviceInfo(
    val model: String,
    val manufacturer: String,
    val sdkInt: Int,
    val isTv: Boolean,
    val totalMemBytes: Long,
    val availMemBytes: Long,
    val canTrimOtherApps: Boolean,
  )

  data class TrimReport(
    val success: Boolean,
    val freedBytes: Long,
    val availMemBytes: Long,
    val killedCount: Int,
    val model: String,
    val skippedReason: String? = null,
  )

  /**
   * Returns true when [pkg] belongs to core Android/NVIDIA services, explicit
   * user essentials, or [extraProtected] dynamic packages (launcher, IME, etc.).
   */
  internal fun isPackageProtected(pkg: String, extraProtected: Set<String> = emptySet()): Boolean {
    if (pkg in PROTECTED_EXACT_PACKAGES || pkg in extraProtected) return true
    return PROTECTED_PACKAGE_PREFIXES.any { prefix -> pkg == prefix || pkg.startsWith("$prefix.") }
  }

  private fun isTvDevice(context: Context): Boolean =
    context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

  private fun isPackageInstalled(pm: PackageManager, pkg: String): Boolean = try {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
    } else {
      @Suppress("DEPRECATION")
      pm.getPackageInfo(pkg, 0)
    }
    true
  } catch (_: Throwable) {
    false
  }

  fun collectDeviceInfo(context: Context): DeviceInfo {
    val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
    val memInfo = ActivityManager.MemoryInfo()
    activityManager?.getMemoryInfo(memInfo)
    val isTv = isTvDevice(context)
    val canTrim = Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || isTv
    return DeviceInfo(
      model = Build.MODEL ?: "Android",
      manufacturer = Build.MANUFACTURER ?: "",
      sdkInt = Build.VERSION.SDK_INT,
      isTv = isTv,
      totalMemBytes = memInfo.totalMem,
      availMemBytes = memInfo.availMem,
      canTrimOtherApps = canTrim,
    )
  }

  fun trimBackgroundProcessesAsync(context: Context) {
    val appContext = context.applicationContext
    trimExecutor.execute {
      runCatching { trimBackgroundProcesses(appContext) }
    }
  }

  fun trimBackgroundProcesses(context: Context): TrimReport {
    val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
      ?: return TrimReport(
        success = false,
        freedBytes = 0L,
        availMemBytes = 0L,
        killedCount = 0,
        model = Build.MODEL ?: "Android",
        skippedReason = "no_activity_manager",
      )

    val memInfoBefore = ActivityManager.MemoryInfo()
    activityManager.getMemoryInfo(memInfoBefore)
    val availMemBefore = memInfoBefore.availMem
    val isTv = isTvDevice(context)

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && !isTv) {
      return TrimReport(
        success = true,
        freedBytes = 0L,
        availMemBytes = availMemBefore,
        killedCount = 0,
        model = Build.MODEL ?: "Android",
        skippedReason = "android_14_restricted",
      )
    }

    val dynamicProtected = mutableSetOf<String>()
    dynamicProtected.add(context.packageName)

    try {
      val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
      val resolveInfo = context.packageManager.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)
      resolveInfo?.activityInfo?.packageName?.let { dynamicProtected.add(it) }
    } catch (t: Throwable) {
      Log.w(TAG, "Could not resolve default Home launcher for protection", t)
    }

    try {
      val enabledServices = Settings.Secure.getString(
        context.contentResolver,
        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
      ).orEmpty()
      for (component in enabledServices.split(":")) {
        val pkg = component.split("/").firstOrNull()?.trim()
        if (!pkg.isNullOrEmpty()) dynamicProtected.add(pkg)
      }
    } catch (t: Throwable) {
      Log.w(TAG, "Could not resolve enabled accessibility services", t)
    }

    val runningProcesses = try {
      activityManager.runningAppProcesses.orEmpty()
    } catch (t: Throwable) {
      Log.w(TAG, "Could not inspect running app processes", t)
      emptyList()
    }
    val runningPackages = runningProcesses.flatMap { it.pkgList?.toList().orEmpty() }.toSet()

    val killedPackages = mutableSetOf<String>()
    val pm = context.packageManager

    for (target in KNOWN_BACKGROUND_STREAMING_TARGETS) {
      if (!isPackageProtected(target, dynamicProtected) &&
        (target in runningPackages || isPackageInstalled(pm, target))
      ) {
        try {
          activityManager.killBackgroundProcesses(target)
          if (target in runningPackages) killedPackages.add(target)
        } catch (t: Throwable) {
          Log.d(TAG, "Error trimming background package $target", t)
        }
      }
    }

    for (process in runningProcesses) {
      if (process.importance > ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE) {
        val pkgList = process.pkgList ?: continue
        for (pkg in pkgList) {
          if (!isPackageProtected(pkg, dynamicProtected) && pkg !in killedPackages) {
            try {
              activityManager.killBackgroundProcesses(pkg)
              killedPackages.add(pkg)
            } catch (t: Throwable) {
              Log.d(TAG, "Error trimming running background package $pkg", t)
            }
          }
        }
      }
    }

    try {
      System.gc()
    } catch (_: Throwable) {}

    val memInfoAfter = ActivityManager.MemoryInfo()
    activityManager.getMemoryInfo(memInfoAfter)
    val availMemAfter = memInfoAfter.availMem
    val freedBytes = (availMemAfter - availMemBefore).coerceAtLeast(0L)

    Log.i(
      TAG,
      "Trimmed ${killedPackages.size} running packages. Freed ~${freedBytes / (1024 * 1024)}MB. " +
        "Avail RAM: ${availMemAfter / (1024 * 1024)}MB",
    )

    return TrimReport(
      success = true,
      freedBytes = freedBytes,
      availMemBytes = availMemAfter,
      killedCount = killedPackages.size,
      model = Build.MODEL ?: "Android",
    )
  }
}
