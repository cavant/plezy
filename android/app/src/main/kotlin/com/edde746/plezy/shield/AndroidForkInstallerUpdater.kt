package com.edde746.plezy.shield

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import com.edde746.plezy.ui.updates.InstallerUpdate
import com.edde746.plezy.ui.updates.InstallerUpdater
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Native Android / Shield TV OTA updater implementing Plezy 3.0's [InstallerUpdater].
 *
 * Fetches `cavant/plezy` GitHub Releases (including beta pre-releases and `-shield.N`
 * fork releases), picks the matching ABI APK, verifies SHA-256 against `SHA256SUMS.txt`
 * when present, and launches Android's PackageInstaller via `FileProvider`.
 */
internal class AndroidForkInstallerUpdater(
  private val context: Context,
  private val activityProvider: () -> Activity?,
  private val currentVersion: String,
) : InstallerUpdater {

  private data class ForkReleaseUpdate(
    override val version: String,
    override val notesUrl: String?,
    val assetName: String,
    val downloadUrl: String,
    val sha256SumsUrl: String?,
  ) : InstallerUpdate

  override suspend fun check(): InstallerUpdate? = withContext(Dispatchers.IO) {
    val jsonText = fetchText(RELEASES_API_URL)
    val releases = JSONArray(jsonText)
    var best: ForkReleaseUpdate? = null
    val preferredAbi = resolvePreferredAbi()

    for (i in 0 until releases.length()) {
      val release = releases.optJSONObject(i) ?: continue
      if (release.optBoolean("draft", false)) continue
      val rawTag = release.optString("tag_name", "").trim()
      if (rawTag.isEmpty()) continue
      val candidateVersion = rawTag.removePrefix("v")
      if (!isNewerVersion(candidateVersion, currentVersion)) continue

      val asset = selectApkAsset(release.optJSONArray("assets"), preferredAbi) ?: continue
      val currentBest = best
      if (currentBest == null || isNewerVersion(candidateVersion, currentBest.version)) {
        best = ForkReleaseUpdate(
          version = candidateVersion,
          notesUrl = release.optString("html_url").takeIf { it.isNotBlank() },
          assetName = asset.assetName,
          downloadUrl = asset.downloadUrl,
          sha256SumsUrl = asset.sha256SumsUrl,
        )
      }
    }
    best
  }

  override suspend fun install(update: InstallerUpdate, progress: (Float) -> Unit) = withContext(Dispatchers.IO) {
    val forkUpdate = update as? ForkReleaseUpdate
      ?: throw IllegalArgumentException("Unsupported update payload: ${update::class.simpleName}")

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.packageManager.canRequestPackageInstalls()) {
      openUnknownAppSourcesSettings()
      throw SecurityException("Enable 'Install unknown apps' for Plezy in Android Settings, then retry.")
    }

    val apkFile = File(context.cacheDir, "plezy_update.apk")
    if (apkFile.exists()) apkFile.delete()

    var succeeded = false
    try {
      downloadFile(forkUpdate.downloadUrl, apkFile, progress)
      verifyChecksumIfAvailable(apkFile, forkUpdate.assetName, forkUpdate.sha256SumsUrl)
      launchPackageInstaller(apkFile)
      succeeded = true
    } finally {
      if (!succeeded && apkFile.exists()) {
        apkFile.delete()
      }
    }
  }

  private fun openUnknownAppSourcesSettings() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val launcher: Context = activityProvider() ?: context
    val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
      data = Uri.parse("package:${context.packageName}")
      if (launcher !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    launcher.startActivity(intent)
  }

  private fun launchPackageInstaller(apkFile: File) {
    val authority = "${context.packageName}.fileprovider"
    val uri = FileProvider.getUriForFile(context, authority, apkFile)
    val installIntent = Intent(Intent.ACTION_VIEW).apply {
      setDataAndType(uri, "application/vnd.android.package-archive")
      addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
    }
    val resolved = context.packageManager.queryIntentActivities(installIntent, PackageManager.MATCH_DEFAULT_ONLY)
    for (info in resolved) {
      context.grantUriPermission(info.activityInfo.packageName, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val launcher: Context = activityProvider() ?: context
    launcher.startActivity(installIntent)
  }

  private fun verifyChecksumIfAvailable(apkFile: File, assetName: String, sha256SumsUrl: String?) {
    if (sha256SumsUrl.isNullOrBlank()) return
    val manifest = fetchText(sha256SumsUrl)
    val expected = parseExpectedSha256(manifest, assetName)
      ?: throw IOException("Checksum entry missing for $assetName in SHA256SUMS.txt")
    val digest = MessageDigest.getInstance("SHA-256")
    apkFile.inputStream().use { input ->
      val buf = ByteArray(DEFAULT_BUFFER_SIZE)
      while (true) {
        val read = input.read(buf)
        if (read <= 0) break
        digest.update(buf, 0, read)
      }
    }
    val actual = digest.digest().joinToString("") { "%02x".format(it) }
    if (!actual.equals(expected, ignoreCase = true)) {
      throw IOException("APK SHA-256 mismatch (expected $expected, got $actual)")
    }
  }

  private fun resolvePreferredAbi(): String {
    val abis = Build.SUPPORTED_ABIS.orEmpty()
    return when {
      "arm64-v8a" in abis -> "arm64-v8a"
      "armeabi-v7a" in abis -> "armeabi-v7a"
      "x86_64" in abis -> "x86_64"
      else -> "arm64-v8a"
    }
  }

  private fun fetchText(urlString: String): String {
    val conn = openFollowingRedirects(urlString, accept = "application/vnd.github+json")
    try {
      val code = conn.responseCode
      if (code != HttpURLConnection.HTTP_OK) {
        throw IOException("HTTP $code from $urlString")
      }
      return conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    } finally {
      conn.disconnect()
    }
  }

  private fun downloadFile(urlString: String, target: File, progress: (Float) -> Unit) {
    val conn = openFollowingRedirects(urlString, accept = "application/octet-stream")
    try {
      val code = conn.responseCode
      if (code != HttpURLConnection.HTTP_OK) {
        throw IOException("Download failed with HTTP $code")
      }
      val total = conn.contentLengthLong
      var received = 0L
      conn.inputStream.use { input ->
        FileOutputStream(target).use { output ->
          val buf = ByteArray(16 * 1024)
          while (true) {
            val read = input.read(buf)
            if (read <= 0) break
            output.write(buf, 0, read)
            received += read
            if (total > 0L) {
              progress((received.toFloat() / total.toFloat()).coerceIn(0f, 1f))
            }
          }
          output.flush()
        }
      }
      progress(1f)
    } finally {
      conn.disconnect()
    }
  }

  private fun openFollowingRedirects(initialUrl: String, accept: String): HttpURLConnection {
    var currentUrl = initialUrl
    repeat(MAX_REDIRECTS) {
      val conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
        instanceFollowRedirects = false
        connectTimeout = CONNECT_TIMEOUT_MS
        readTimeout = READ_TIMEOUT_MS
        setRequestProperty("Accept", accept)
        setRequestProperty("User-Agent", "Plezy-Shield-OTA")
      }
      val code = conn.responseCode
      if (code in 300..399) {
        val location = conn.getHeaderField("Location")
        conn.disconnect()
        if (location.isNullOrBlank()) throw IOException("Redirect $code without Location header")
        currentUrl = URL(URL(currentUrl), location).toString()
      } else {
        return conn
      }
    }
    throw IOException("Too many redirects for $initialUrl")
  }

  internal data class SelectedAsset(
    val assetName: String,
    val downloadUrl: String,
    val sha256SumsUrl: String?,
  )

  internal companion object {
    private const val RELEASES_API_URL = "https://api.github.com/repos/cavant/plezy/releases?per_page=10"
    private const val CONNECT_TIMEOUT_MS = 15_000
    private const val READ_TIMEOUT_MS = 30_000
    private const val MAX_REDIRECTS = 6

    private data class ParsedVersion(
      val major: Int,
      val minor: Int,
      val patch: Int,
      val isStable: Boolean,
      val betaNum: Int,
      val shieldNum: Int,
    ) : Comparable<ParsedVersion> {
      override fun compareTo(other: ParsedVersion): Int {
        if (major != other.major) return major.compareTo(other.major)
        if (minor != other.minor) return minor.compareTo(other.minor)
        if (patch != other.patch) return patch.compareTo(other.patch)
        if (isStable != other.isStable) return isStable.compareTo(other.isStable)
        if (betaNum != other.betaNum) return betaNum.compareTo(other.betaNum)
        return shieldNum.compareTo(other.shieldNum)
      }
    }

    internal fun isNewerVersion(candidate: String, current: String): Boolean {
      val next = parseVersion(candidate) ?: return false
      val now = parseVersion(current) ?: return false
      return next > now
    }

    private fun parseVersion(raw: String): ParsedVersion? {
      val cleaned = raw.trim().removePrefix("v").substringBefore('+')
      if (cleaned.isEmpty()) return null
      val core = cleaned.substringBefore('-')
      val suffix = if ('-' in cleaned) cleaned.substringAfter('-') else ""
      val parts = core.split('.')
      val major = parts.getOrNull(0)?.toIntOrNull() ?: return null
      val minor = parts.getOrNull(1)?.toIntOrNull() ?: 0
      val patch = parts.getOrNull(2)?.toIntOrNull() ?: 0

      val betaMatch = Regex("""(?:^|[.-])beta\.(\d+)""").find(suffix)
      val shieldMatch = Regex("""(?:^|[.-])shield\.(\d+)""").find(suffix)
      val isStable = betaMatch == null && !suffix.contains("alpha") && !suffix.contains("rc")
      val betaNum = betaMatch?.groupValues?.get(1)?.toIntOrNull() ?: 0
      val shieldNum = shieldMatch?.groupValues?.get(1)?.toIntOrNull() ?: 0
      return ParsedVersion(major, minor, patch, isStable, betaNum, shieldNum)
    }

    internal fun parseExpectedSha256(manifest: String, assetName: String): String? {
      val target = assetName.substringAfterLast('/').trim()
      val lineRegex = Regex("""^([a-fA-F0-9]{64})\s+\*?(.+)$""")
      for (rawLine in manifest.lineSequence()) {
        val line = rawLine.trim()
        if (line.isEmpty()) continue
        val match = lineRegex.matchEntire(line) ?: continue
        val digest = match.groupValues[1].lowercase()
        val fileName = match.groupValues[2].trim().substringAfterLast('/')
        if (fileName == target) return digest
      }
      return null
    }

    internal fun selectApkAsset(assets: JSONArray?, preferredAbi: String): SelectedAsset? {
      if (assets == null) return null
      var sha256Url: String? = null
      var matchedAbi: Pair<String, String>? = null
      var fallbackApk: Pair<String, String>? = null

      for (i in 0 until assets.length()) {
        val obj: JSONObject = assets.optJSONObject(i) ?: continue
        val name = obj.optString("name", "")
        val url = obj.optString("browser_download_url", "")
        if (name.isEmpty() || url.isEmpty()) continue
        if (name == "SHA256SUMS.txt") {
          sha256Url = url
        } else if (name.endsWith(".apk")) {
          if (preferredAbi in name && matchedAbi == null) {
            matchedAbi = name to url
          } else if (fallbackApk == null) {
            fallbackApk = name to url
          }
        }
      }

      val chosen = matchedAbi ?: fallbackApk ?: return null
      return SelectedAsset(chosen.first, chosen.second, sha256Url)
    }
  }
}
