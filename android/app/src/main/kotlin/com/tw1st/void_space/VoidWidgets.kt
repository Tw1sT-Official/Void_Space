package com.tw1st.void_space

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.RemoteViews

class VoidSoundPlayerWidget : AppWidgetProvider() {

    companion object {
        fun updateAll(context: Context) {
            try {
                val mgr = AppWidgetManager.getInstance(context)
                val cn = ComponentName(context, VoidSoundPlayerWidget::class.java)
                val ids = mgr.getAppWidgetIds(cn)
                if (ids.isNotEmpty()) {
                    for (id in ids) {
                        updateSingle(context, mgr, id)
                    }
                }
            } catch (_: Exception) {}
        }

        private fun servicePending(context: Context, action: String, reqCode: Int): PendingIntent {
            val intent = Intent(context, VoidAudioService::class.java).apply { this.action = action }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                PendingIntent.getForegroundService(context, reqCode, intent, flags)
            } else {
                PendingIntent.getService(context, reqCode, intent, flags)
            }
        }

        private fun openSoundPending(context: Context, reqCode: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                action = "com.tw1st.void_space.LAUNCH_sound"
                putExtra("launch_target", "sound")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(
                context,
                reqCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun updateSingle(context: Context, mgr: AppWidgetManager, widgetId: Int) {
            val views = RemoteViews(context.packageName, R.layout.widget_sound_player)
            val playing = VoidAudioService.isPlaying()
            val hasTrack = !VoidAudioService.currentPath.isNullOrBlank()
            val title = if (hasTrack) VoidAudioService.currentTitle else "Void Sound"
            val status = when {
                playing -> "Playing • Void Sound"
                hasTrack -> "Paused • Void Sound"
                else -> "Tap list to browse tracks"
            }

            views.setTextViewText(R.id.widget_sound_title, title)
            views.setTextViewText(R.id.widget_sound_status, status)
            views.setImageViewResource(
                R.id.widget_btn_play_pause,
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
            )

            views.setOnClickPendingIntent(R.id.widget_btn_prev, servicePending(context, VoidAudioService.ACTION_PREV, 201))
            views.setOnClickPendingIntent(R.id.widget_btn_play_pause, servicePending(context, VoidAudioService.ACTION_TOGGLE, 202))
            views.setOnClickPendingIntent(R.id.widget_btn_next, servicePending(context, VoidAudioService.ACTION_NEXT, 203))
            views.setOnClickPendingIntent(R.id.widget_btn_list, openSoundPending(context, 204))
            views.setOnClickPendingIntent(R.id.widget_sound_info, openSoundPending(context, 205))
            views.setOnClickPendingIntent(R.id.widget_sound_icon, openSoundPending(context, 206))

            mgr.updateAppWidget(widgetId, views)
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        updateAll(context)
    }
}
