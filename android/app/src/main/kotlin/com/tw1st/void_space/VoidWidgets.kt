package com.tw1st.void_space

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

abstract class BaseVoidWidget(
    private val targetKey: String,
    private val labelText: String,
    private val iconResId: Int,
    private val requestCode: Int
) : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_shortcut)
            views.setImageViewResource(R.id.widget_icon, iconResId)
            views.setTextViewText(R.id.widget_label, labelText)

            val intent = Intent(context, MainActivity::class.java).apply {
                action = "com.tw1st.void_space.LAUNCH_$targetKey"
                putExtra("launch_target", targetKey)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pending = PendingIntent.getActivity(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}

class VoidVisionWidget : BaseVoidWidget("vision", "Void Vision", R.drawable.ic_widget_vision, 101)
class VoidSoundWidget : BaseVoidWidget("sound", "Void Sound", R.drawable.ic_widget_sound, 102)
class VoidReaderWidget : BaseVoidWidget("reader", "Void Reader", R.drawable.ic_widget_reader, 103)
class VoidTransferWidget : BaseVoidWidget("transfer", "Void Transfer", R.drawable.ic_widget_transfer, 104)
class VoidEditorWidget : BaseVoidWidget("editor", "Void Editor", R.drawable.ic_widget_editor, 105)
class VoidDownloaderWidget : BaseVoidWidget("downloader", "Void Downloader", R.drawable.ic_widget_downloader, 106)
