package com.edde746.plezy.playback.report

import com.edde746.plezy.model.MediaItem

/** Playback lifecycle snapshot forwarded to platform smart-home bridges (e.g. Home Assistant). */
data class HomeAssistantPlaybackEvent(
    val state: String,
    val mediaKey: String,
    val title: String?,
    val series: String?,
    val season: Int?,
    val episode: Int?,
    val year: Int?,
    val mediaType: String,
    val positionMs: Long,
    val durationMs: Long,
)

/**
 * Lightweight KMP bridge allowing Android's [AndroidHomeAssistantSync] to observe
 * playback state transitions without modifying core player UI screens.
 */
object HomeAssistantSyncBridge {
    @Volatile
    var listener: ((HomeAssistantPlaybackEvent) -> Unit)? = null

    fun dispatch(state: String, item: MediaItem, positionMs: Long, durationMs: Long) {
        val active = listener ?: return
        active(
            HomeAssistantPlaybackEvent(
                state = state,
                mediaKey = "${item.backend.name.lowercase()}:${item.id}",
                title = item.title,
                series = item.grandparentTitle,
                season = item.parentIndex,
                episode = item.index,
                year = item.year,
                mediaType = item.kind.name.lowercase(),
                positionMs = positionMs,
                durationMs = durationMs,
            ),
        )
    }
}
