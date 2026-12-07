package com.edde746.plezy.shield

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.edde746.plezy.ui.components.ButtonStyle
import com.edde746.plezy.ui.components.Chevron
import com.edde746.plezy.ui.components.GroupHeader
import com.edde746.plezy.ui.components.PlezyButton
import com.edde746.plezy.ui.components.PlezyToggleSurface
import com.edde746.plezy.ui.components.RowGroup
import com.edde746.plezy.ui.components.GroupRow
import com.edde746.plezy.ui.components.RowSwitch
import com.edde746.plezy.ui.components.TextAndTrailing
import com.edde746.plezy.ui.components.TextFieldDialog
import com.edde746.plezy.ui.components.groupShape
import com.edde746.plezy.ui.icons.PlezyIcons
import com.edde746.plezy.ui.theme.PlezyColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Self-contained Compose Settings groups for NVIDIA Shield TV tuning and Home
 * Assistant webhook sync, rendered inside Plezy 3.0's Settings → General page.
 */
@Composable
internal fun ShieldCustomSettingsSection(
  context: Context,
  isTv: Boolean,
  onMessage: (text: String, error: Boolean) -> Unit,
) {
  val scope = rememberCoroutineScope()
  var deviceInfo by remember { mutableStateOf<ShieldMemoryOptimizer.DeviceInfo?>(null) }
  var showWebhookDialog by remember { mutableStateOf(false) }

  LaunchedEffect(Unit) {
    ShieldCustomPrefs.ensureInitialized(context, isTv)
    deviceInfo = withContext(Dispatchers.IO) { ShieldMemoryOptimizer.collectDeviceInfo(context) }
  }

  val shieldEnabled = ShieldCustomPrefs.shieldOptimizationEnabled
  val mpvQueueEnabled = ShieldCustomPrefs.mpvQueueTuningEnabled
  val demuxerMb = ShieldCustomPrefs.demuxerBudgetMb
  val shaderBypassEnabled = ShieldCustomPrefs.shaderBypassEnabled
  val autoRamTrimEnabled = ShieldCustomPrefs.autoRamTrimEnabled
  val haEnabled = ShieldCustomPrefs.homeAssistantEnabled
  val haUrl = ShieldCustomPrefs.homeAssistantWebhookUrl

  val canTrimOtherApps = deviceInfo?.canTrimOtherApps ?: true
  val deviceSubtitle = remember(deviceInfo) {
    val info = deviceInfo
    if (info == null) {
      "Defaults ON for Android TV (3 GB Shield tuning) and OFF for phones/tablets"
    } else {
      val availMb = info.availMemBytes / (1024 * 1024)
      val totalMb = info.totalMemBytes / (1024 * 1024)
      val profile = if (info.isTv) "Android TV" else "Mobile/Tablet"
      "${info.model} ($profile) • $availMb / $totalMb MB RAM free"
    }
  }

  val shieldRows = buildList<@Composable (Shape) -> Unit> {
    add { shape ->
      ShieldToggleRow(
        title = "NVIDIA Shield TV Optimizations",
        subtitle = deviceSubtitle,
        checked = shieldEnabled,
        icon = PlezyIcons.Memory,
        shape = shape,
        onCheckedChange = { next ->
          ShieldCustomPrefs.setShieldOptimizationEnabled(context, isTv, next)
          onMessage(
            if (next) "Shield TV optimizations enabled (applies on next playback)"
            else "Shield TV optimizations disabled (standard phone/tablet defaults)",
            false,
          )
        },
      )
    }
    if (shieldEnabled) {
      add { shape ->
        ShieldToggleRow(
          title = "MPV Decode Queue & 1s Startup Buffer",
          subtitle = "3-frame MediaCodec cap & network stutter guard (#3133)",
          checked = mpvQueueEnabled,
          icon = PlezyIcons.Speed,
          shape = shape,
          onCheckedChange = { ShieldCustomPrefs.setMpvQueueTuningEnabled(context, isTv, it) },
        )
      }
      if (mpvQueueEnabled) {
        add { shape ->
          GroupRow(
            title = "Shield Demuxer Buffer Cap",
            subtitle = if (demuxerMb <= ShieldCustomPrefs.DEMUXER_MB_STRICT) {
              "48 MiB (Strict 3 GB RAM ceiling)"
            } else {
              "64 MiB (Recommended 4K UHD remux headroom)"
            },
            value = "$demuxerMb MiB",
            icon = PlezyIcons.Layers,
            shape = shape,
            onClick = {
              val next = if (demuxerMb <= ShieldCustomPrefs.DEMUXER_MB_STRICT) {
                ShieldCustomPrefs.DEMUXER_MB_REMUX
              } else {
                ShieldCustomPrefs.DEMUXER_MB_STRICT
              }
              ShieldCustomPrefs.setDemuxerBudgetMb(context, isTv, next)
            },
          )
        }
      }
      add { shape ->
        ShieldToggleRow(
          title = "DoVi/HDR10 Direct Overlay Shader Bypass",
          subtitle = "Clears GLSL shaders so 10-bit hardware overlay stays active",
          checked = shaderBypassEnabled,
          icon = PlezyIcons.ShowChart,
          shape = shape,
          onCheckedChange = { ShieldCustomPrefs.setShaderBypassEnabled(context, isTv, it) },
        )
      }
      if (canTrimOtherApps) {
        add { shape ->
          ShieldToggleRow(
            title = "Auto-Trim Background Streaming Apps",
            subtitle = "Reclaims RAM on playback start while protecting launchers & ABS",
            checked = autoRamTrimEnabled,
            icon = PlezyIcons.Settings,
            shape = shape,
            onCheckedChange = { ShieldCustomPrefs.setAutoRamTrimEnabled(context, isTv, it) },
          )
        }
        add { shape ->
          GroupRow(
            title = "Trim Background Memory Now",
            subtitle = "Reclaim RAM from inactive background streaming apps",
            icon = PlezyIcons.PlayArrow,
            shape = shape,
            onClick = {
              scope.launch {
                val report = withContext(Dispatchers.IO) { ShieldMemoryOptimizer.trimBackgroundProcesses(context) }
                deviceInfo = withContext(Dispatchers.IO) { ShieldMemoryOptimizer.collectDeviceInfo(context) }
                if (!report.success) {
                  onMessage("Background memory trim unavailable", true)
                } else if (report.skippedReason == "android_14_restricted") {
                  onMessage("Cross-app background trimming is restricted on Android 14+ mobile", false)
                } else {
                  val freedMb = report.freedBytes / (1024 * 1024)
                  val availMb = report.availMemBytes / (1024 * 1024)
                  onMessage("Trimmed ${report.killedCount} running apps (Freed ~${freedMb}MB, Avail: ${availMb}MB)", false)
                }
              }
            },
          )
        }
      }
    }
  }

  Column(Modifier.fillMaxWidth()) {
    GroupHeader("NVIDIA Shield TV & Hardware Tuning")
    RowGroup {
      shieldRows.forEachIndexed { index, renderRow ->
        renderRow(groupShape(index, shieldRows.size))
      }
    }

    GroupHeader("Smart Home (Home Assistant)")
    RowGroup {
      ShieldToggleRow(
        title = "Home Assistant Webhook",
        subtitle = "Zero-latency play/pause/stop sync (defaults ON for TV, OFF for phones)",
        checked = haEnabled,
        icon = PlezyIcons.Home,
        shape = groupShape(0, 3),
        onCheckedChange = { ShieldCustomPrefs.setHomeAssistantEnabled(context, isTv, it) },
      )
      GroupRow(
        title = "Webhook URL",
        subtitle = haUrl.ifBlank { "HTTP endpoint for Home Assistant automation trigger" },
        icon = PlezyIcons.Info,
        shape = groupShape(1, 3),
        trailing = { Chevron() },
        onClick = { showWebhookDialog = true },
      )
      GroupRow(
        title = "Test Webhook Connection",
        subtitle = "Send an instant test ping to Home Assistant",
        icon = PlezyIcons.PlayArrow,
        shape = groupShape(2, 3),
        onClick = {
          onMessage("Sending test ping to Home Assistant...", false)
          scope.launch {
            val ok = withContext(Dispatchers.IO) { AndroidHomeAssistantSync.sendTestPing(context, isTv) }
            onMessage(
              if (ok) "Home Assistant webhook responded successfully!" else "Could not reach Home Assistant webhook URL",
              !ok,
            )
          }
        },
      )
    }
  }

  if (showWebhookDialog) {
    val state = remember(haUrl) { TextFieldState(haUrl) }
    TextFieldDialog(
      title = "Home Assistant Webhook URL",
      state = state,
      onSubmit = { value ->
        ShieldCustomPrefs.setHomeAssistantWebhookUrl(context, isTv, value)
        showWebhookDialog = false
      },
      onCancel = { showWebhookDialog = false },
      probe = "shield.ha_url",
      label = "Webhook URL",
      hint = ShieldCustomPrefs.DEFAULT_HA_WEBHOOK_URL,
      keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
      monospace = true,
      leading = {
        PlezyButton(
          "Reset",
          {
            ShieldCustomPrefs.setHomeAssistantWebhookUrl(context, isTv, ShieldCustomPrefs.DEFAULT_HA_WEBHOOK_URL)
            showWebhookDialog = false
          },
          style = ButtonStyle.TEXT,
        )
      },
    )
  }
}

@Composable
private fun ShieldToggleRow(
  title: String,
  subtitle: String,
  checked: Boolean,
  icon: ImageVector,
  shape: Shape,
  onCheckedChange: (Boolean) -> Unit,
) {
  PlezyToggleSurface(
    checked = checked,
    onCheckedChange = onCheckedChange,
    modifier = Modifier.fillMaxWidth(),
    shape = shape,
    role = Role.Switch,
  ) {
    Row(
      Modifier.heightIn(min = 56.dp).padding(start = 16.dp, end = 12.dp, top = 10.dp, bottom = 10.dp),
      verticalAlignment = Alignment.CenterVertically,
      horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
      Icon(icon, contentDescription = null, Modifier.size(22.dp), tint = PlezyColors.MutedContent)
      TextAndTrailing(
        text = {
          Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium))
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = PlezyColors.MutedContent)
          }
        },
        trailing = { RowSwitch(checked = checked) },
        modifier = Modifier.weight(1f),
      )
    }
  }
}
