package com.tw1st.void_space

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.Virtualizer
import android.media.audiofx.Visualizer
import kotlin.math.sin
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.core.app.NotificationCompat
import java.io.File
import kotlin.math.hypot

class VoidAudioService : Service() {

    companion object {
        const val CHANNEL_ID = "void_sound_playback_v4"
        const val NOTIF_ID = 4201
        const val ACTION_PLAY = "com.tw1st.void_space.AUDIO_PLAY"
        const val ACTION_TOGGLE = "com.tw1st.void_space.AUDIO_TOGGLE"
        const val ACTION_NEXT = "com.tw1st.void_space.AUDIO_NEXT"
        const val ACTION_PREV = "com.tw1st.void_space.AUDIO_PREV"
        const val ACTION_SEEK = "com.tw1st.void_space.AUDIO_SEEK"
        const val ACTION_STOP = "com.tw1st.void_space.AUDIO_STOP"
        const val BAND_COUNT = 32
        const val PAUSE_TIMEOUT_MS = 5 * 60 * 1000L // 5 minutes

        @Volatile var currentPath: String? = null
        @Volatile var currentTitle: String = "Void Sound"
        @Volatile var playlist: MutableList<String> = mutableListOf()
        @Volatile var upNextQueue: MutableList<String> = mutableListOf()
        @Volatile var playedHistory: MutableList<String> = mutableListOf()
        @Volatile private var shuffleDeck: MutableList<Int> = mutableListOf()
        @Volatile var currentIndex: Int = 0
        // 0 = No Loop, 1 = Loop All, 2 = Loop 1 File
        @Volatile var loopMode: Int = 0
        @Volatile var isShuffleOn: Boolean = false
        @Volatile var mediaPlayer: MediaPlayer? = null
        @Volatile var isPrepared: Boolean = false

        fun rebuildShuffleDeck(excludeIndex: Int = currentIndex) {
            synchronized(shuffleDeck) {
                shuffleDeck.clear()
                if (playlist.size <= 1) return
                val indices = playlist.indices.filter { it != excludeIndex }.toMutableList()
                indices.shuffle()
                shuffleDeck.addAll(indices)
            }
        }

        fun recordPlayed(path: String) {
            synchronized(playedHistory) {
                playedHistory.remove(path)
                playedHistory.add(0, path)
                if (playedHistory.size > 50) {
                    playedHistory.removeAt(playedHistory.lastIndex)
                }
            }
        }
        @Volatile var fftBands: DoubleArray = DoubleArray(BAND_COUNT) { 0.04 }
        @Volatile var onFftListener: ((List<Double>) -> Unit)? = null

        // Real Native Android Audio FX (Equalizer, BassBoost, Virtualizer)
        @Volatile var eqEnabled: Boolean = false
        @Volatile var eqPreset: String = "Flat"
        @Volatile var eqBandsMb: IntArray = intArrayOf(0, 0, 0, 0, 0) // 5 bands, -1500..1500 mB
        @Volatile var bassBoostStrength: Int = 0 // 0..1000
        @Volatile var virtualizerStrength: Int = 0 // 0..1000
        @Volatile private var activeEqualizer: Equalizer? = null
        @Volatile private var activeBassBoost: BassBoost? = null
        @Volatile private var activeVirtualizer: Virtualizer? = null

        fun applyAudioEffects() {
            try {
                activeEqualizer?.let { eq ->
                    eq.enabled = eqEnabled
                    val numBands = eq.numberOfBands.toInt()
                    val range = eq.bandLevelRange
                    val minLv = range[0].toInt()
                    val maxLv = range[1].toInt()
                    for (i in 0 until numBands) {
                        val target = if (i < eqBandsMb.size) eqBandsMb[i] else 0
                        eq.setBandLevel(i.toShort(), target.coerceIn(minLv, maxLv).toShort())
                    }
                }
            } catch (_: Exception) {}
            try {
                activeBassBoost?.let { bb ->
                    bb.enabled = eqEnabled && bassBoostStrength > 0
                    if (bb.strengthSupported) {
                        bb.setStrength(bassBoostStrength.coerceIn(0, 1000).toShort())
                    }
                }
            } catch (_: Exception) {}
            try {
                activeVirtualizer?.let { vz ->
                    vz.enabled = eqEnabled && virtualizerStrength > 0
                    if (vz.strengthSupported) {
                        vz.setStrength(virtualizerStrength.coerceIn(0, 1000).toShort())
                    }
                }
            } catch (_: Exception) {}
        }

        fun isPlaying(): Boolean = try { isPrepared && mediaPlayer?.isPlaying == true } catch (_: Exception) { false }
        fun positionMs(): Int = try { if (isPrepared) mediaPlayer?.currentPosition ?: 0 else 0 } catch (_: Exception) { 0 }
        fun durationMs(): Int = try { if (isPrepared) mediaPlayer?.duration ?: 0 else 0 } catch (_: Exception) { 0 }

        fun addToQueue(path: String, playNext: Boolean) {
            synchronized(upNextQueue) {
                if (playNext) upNextQueue.add(0, path) else upNextQueue.add(path)
            }
        }

        fun removeFromQueue(index: Int) {
            synchronized(upNextQueue) {
                if (index in upNextQueue.indices) upNextQueue.removeAt(index)
            }
        }

        fun clearQueue() {
            synchronized(upNextQueue) { upNextQueue.clear() }
        }
    }

    private var mediaSession: MediaSessionCompat? = null
    private var visualizer: Visualizer? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var fallbackTick = 0
    private var fallbackRunning = false
    private val fallbackFftRunnable = object : Runnable {
        override fun run() {
            if (!fallbackRunning) return
            if (isPlaying()) {
                fallbackTick++
                val t = fallbackTick * 0.24
                val bands = DoubleArray(BAND_COUNT)
                for (i in 0 until BAND_COUNT) {
                    val f = i.toDouble() / BAND_COUNT
                    val bass = if (i < 8) 0.28 * (bassBoostStrength / 1000.0 + 0.6) else 0.0
                    val w1 = 0.5 + 0.5 * sin(t * (1.2 + f * 3.1) + i * 0.42)
                    val w2 = 0.5 + 0.5 * sin(t * (2.1 - f * 1.4) + i * 0.85)
                    bands[i] = ((w1 * 0.55 + w2 * 0.45) * (0.85 - f * 0.35) + bass).coerceIn(0.08, 0.96)
                }
                fftBands = bands
                notifyFft()
            } else {
                fftBands = DoubleArray(BAND_COUNT) { 0.04 }
                notifyFft()
            }
            mainHandler.postDelayed(this, 60L)
        }
    }
    private val pauseAutoStopRunnable = Runnable {
        if (!isPlaying()) {
            stopPlayback()
            stopSelf()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // Audio focus: one listener and request, reused so we never steal focus from ourselves.
    private var hasAudioFocus = false
    private var resumeOnFocusGain = false
    private var focusRequest: AudioFocusRequest? = null

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                mediaPlayer?.takeIf { isPrepared }?.setVolume(1f, 1f)
                if (resumeOnFocusGain) resumePlayback()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                val wasPlaying = isPlaying() || !isPrepared || resumeOnFocusGain
                pausePlayback(autoStop = false)
                resumeOnFocusGain = wasPlaying
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->
                mediaPlayer?.takeIf { isPrepared }?.setVolume(0.3f, 0.3f)
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasAudioFocus = false
                pausePlayback()
            }
        }
    }

    /** Headphones unplugged or Bluetooth disconnected. */
    private var holdPlayback = false
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != AudioManager.ACTION_AUDIO_BECOMING_NOISY) return
            if (!isPrepared) holdPlayback = true
            pausePlayback()
        }
    }

    private fun resumePlayback() {
        holdPlayback = false
        val mp = mediaPlayer?.takeIf { isPrepared } ?: return
        if (!hasAudioFocus && !requestMusicAudioFocus()) return
        resumeOnFocusGain = false
        cancelPauseAutoStop()
        mp.start()
        updateMediaStateAndNotif()
    }

    private fun pausePlayback(autoStop: Boolean = true) {
        resumeOnFocusGain = false
        val mp = mediaPlayer?.takeIf { isPrepared } ?: return
        if (mp.isPlaying) {
            mp.pause()
            if (autoStop) schedulePauseAutoStop()
            updateMediaStateAndNotif()
        }
    }

    override fun onCreate() {
        super.onCreate()
        registerReceiver(noisyReceiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        createChannel()
        mediaSession = MediaSessionCompat(this, "VoidSoundSession").apply {
            // Ensure hardware volume buttons adjust music stream smoothly even while screen is locked
            setPlaybackToLocal(AudioManager.STREAM_MUSIC)
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onPlay() { resumePlayback() }
                override fun onPause() { pausePlayback() }
                override fun onSkipToNext() { playNext() }
                override fun onSkipToPrevious() { playPrev() }
                override fun onSeekTo(pos: Long) {
                    try { mediaPlayer?.takeIf { isPrepared }?.seekTo(pos.toInt()); updateMediaStateAndNotif() } catch (_: Exception) {}
                }
                override fun onStop() {
                    stopPlayback()
                    stopSelf()
                }
            })
            isActive = true
        }
    }

    private fun schedulePauseAutoStop() {
        mainHandler.removeCallbacks(pauseAutoStopRunnable)
        mainHandler.postDelayed(pauseAutoStopRunnable, PAUSE_TIMEOUT_MS)
    }

    private fun cancelPauseAutoStop() {
        mainHandler.removeCallbacks(pauseAutoStopRunnable)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PLAY -> {
                cancelPauseAutoStop()
                val list = intent.getStringArrayListExtra("playlist")
                if (list != null && list.isNotEmpty()) {
                    playlist = list.toMutableList()
                }
                val idx = intent.getIntExtra("index", currentIndex)
                val seekPos = intent.getIntExtra("seekMs", 0)
                if (playlist.isNotEmpty()) {
                    currentIndex = idx.coerceIn(0, playlist.size - 1)
                    if (isShuffleOn) rebuildShuffleDeck(currentIndex)
                    playTrack(playlist[currentIndex], seekPos)
                }
            }
            ACTION_TOGGLE -> {
                if (isPlaying()) pausePlayback() else resumePlayback()
            }
            ACTION_NEXT -> playNext()
            ACTION_PREV -> playPrev()
            ACTION_SEEK -> {
                val pos = intent.getIntExtra("seekMs", 0)
                try {
                    mediaPlayer?.takeIf { isPrepared }?.seekTo(pos)
                    updateMediaStateAndNotif()
                } catch (_: Exception) {}
            }
            ACTION_STOP -> {
                stopPlayback()
                stopSelf()
            }
        }
        return START_STICKY
    }

    private fun releaseVisualizer() {
        fallbackRunning = false
        mainHandler.removeCallbacks(fallbackFftRunnable)
        try {
            visualizer?.enabled = false
            visualizer?.release()
        } catch (_: Exception) {}
        visualizer = null
        releaseAudioEffects()
        fftBands = DoubleArray(BAND_COUNT) { 0.04 }
        notifyFft()
    }

    private fun releaseAudioEffects() {
        try { activeEqualizer?.release() } catch (_: Exception) {}
        try { activeBassBoost?.release() } catch (_: Exception) {}
        try { activeVirtualizer?.release() } catch (_: Exception) {}
        activeEqualizer = null
        activeBassBoost = null
        activeVirtualizer = null
    }

    private fun attachAudioEffects(sessionId: Int) {
        releaseAudioEffects()
        if (sessionId <= 0) return
        try { activeEqualizer = Equalizer(0, sessionId) } catch (_: Exception) { activeEqualizer = null }
        try { activeBassBoost = BassBoost(0, sessionId) } catch (_: Exception) { activeBassBoost = null }
        try { activeVirtualizer = Virtualizer(0, sessionId) } catch (_: Exception) { activeVirtualizer = null }
        applyAudioEffects()
    }

    private fun notifyFft() {
        val listener = onFftListener ?: return
        val snapshot = fftBands.toList()
        mainHandler.post { listener.invoke(snapshot) }
    }

    private fun attachVisualizer(sessionId: Int) {
        releaseVisualizer()
        attachAudioEffects(sessionId)
        if (sessionId <= 0) return
        var realVisOk = false
        try {
            val vis = Visualizer(sessionId)
            val range = Visualizer.getCaptureSizeRange()
            vis.captureSize = range[1].coerceAtMost(512)
            vis.setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(v: Visualizer?, waveform: ByteArray?, samplingRate: Int) {}
                override fun onFftDataCapture(v: Visualizer?, fft: ByteArray?, samplingRate: Int) {
                    if (fft == null || fft.size < 64 || !isPlaying()) {
                        fftBands = DoubleArray(BAND_COUNT) { 0.04 }
                        notifyFft()
                        return
                    }
                    val bands = DoubleArray(BAND_COUNT)
                    val usablePairs = (fft.size / 2) - 1
                    for (i in 0 until BAND_COUNT) {
                        val bin = 1 + (i * usablePairs / (BAND_COUNT + 4)).coerceIn(0, usablePairs - 1)
                        val re = fft[bin * 2].toDouble()
                        val im = fft[bin * 2 + 1].toDouble()
                        val mag = hypot(re, im)
                        bands[i] = (mag / 48.0).coerceIn(0.06, 1.0)
                    }
                    fftBands = bands
                    notifyFft()
                }
            }, Visualizer.getMaxCaptureRate() / 2, false, true)
            vis.enabled = true
            visualizer = vis
            realVisOk = true
        } catch (_: Exception) {
            visualizer = null
        }
        if (!realVisOk) {
            fallbackRunning = true
            mainHandler.post(fallbackFftRunnable)
        }
    }

    private fun requestMusicAudioFocus(): Boolean {
        hasAudioFocus = try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    .setOnAudioFocusChangeListener(focusListener)
                    .build()
                    .also { focusRequest = it }
                am.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                am.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
            }
            result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } catch (e: Exception) {
            android.util.Log.w("VoidAudioService", "Audio focus request failed", e)
            false
        }
        return hasAudioFocus
    }

    private fun abandonMusicAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { am.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(focusListener)
        }
        hasAudioFocus = false
        resumeOnFocusGain = false
    }

    private fun playTrack(path: String, seekMs: Int = 0) {
        cancelPauseAutoStop()
        releaseVisualizer()
        requestMusicAudioFocus()
        holdPlayback = false
        resumeOnFocusGain = false
        isPrepared = false
        try { mediaPlayer?.release() } catch (_: Exception) {}
        currentPath = path
        currentTitle = File(path).nameWithoutExtension
        recordPlayed(path)

        val mp = MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .build()
            )
            setDataSource(path)
            isLooping = (loopMode == 2)
            setOnPreparedListener {
                isPrepared = true
                it.isLooping = (loopMode == 2)
                if (seekMs > 0 && seekMs < it.duration) it.seekTo(seekMs)
                // Stay paused if a call holds audio focus or headphones were just removed.
                if (hasAudioFocus && !holdPlayback) it.start()
                attachVisualizer(it.audioSessionId)
                updateMediaSessionMetadata(it.duration.toLong())
                startForeground(NOTIF_ID, buildNotification())
                VoidSoundPlayerWidget.updateAll(applicationContext)
            }
            setOnErrorListener { _, what, extra ->
                isPrepared = false
                android.util.Log.w("VoidAudioService", "Playback error what=$what extra=$extra path=$path")
                android.widget.Toast.makeText(applicationContext, "Can't play this file", android.widget.Toast.LENGTH_SHORT).show()
                true
            }
            setOnCompletionListener {
                if (loopMode != 2) playNext(autoAdvance = true)
            }
            prepareAsync()
        }
        mediaPlayer = mp
    }

    private fun playNext(autoAdvance: Boolean = false) {
        val queued = synchronized(upNextQueue) {
            if (upNextQueue.isNotEmpty()) upNextQueue.removeAt(0) else null
        }
        if (queued != null) {
            playTrack(queued)
            return
        }
        if (playlist.isEmpty()) return
        if (isShuffleOn && playlist.size > 1) {
            val nextIdx = synchronized(shuffleDeck) {
                if (shuffleDeck.isEmpty()) {
                    if (autoAdvance && loopMode == 0) return@synchronized -1
                    rebuildShuffleDeck(currentIndex)
                }
                if (shuffleDeck.isNotEmpty()) shuffleDeck.removeAt(0) else -1
            }
            if (nextIdx >= 0 && nextIdx in playlist.indices) {
                currentIndex = nextIdx
                playTrack(playlist[currentIndex])
            }
            return
        }
        if (currentIndex + 1 < playlist.size) {
            currentIndex += 1
            playTrack(playlist[currentIndex])
        } else if (loopMode == 1 || !autoAdvance) {
            currentIndex = 0
            playTrack(playlist[currentIndex])
        } else {
            // Reached end of playlist with Loop Off
            updateMediaStateAndNotif()
        }
    }

    private fun playPrev() {
        if (playlist.isEmpty()) return
        currentIndex = (currentIndex - 1 + playlist.size) % playlist.size
        playTrack(playlist[currentIndex])
    }

    private fun stopPlayback() {
        cancelPauseAutoStop()
        releaseVisualizer()
        abandonMusicAudioFocus()
        try {
            mediaPlayer?.stop()
            mediaPlayer?.release()
        } catch (_: Exception) {}
        isPrepared = false
        mediaPlayer = null
        currentPath = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        VoidSoundPlayerWidget.updateAll(applicationContext)
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CHANNEL_ID, "Void Sound Media Controls", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Lock-screen and notification bar playback controls for Void Sound"
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(ch)
        }
    }

    private fun updateMediaSessionMetadata(duration: Long) {
        mediaSession?.setMetadata(
            MediaMetadataCompat.Builder()
                .putString(MediaMetadataCompat.METADATA_KEY_TITLE, currentTitle)
                .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, "Void Sound")
                .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, duration)
                .build()
        )
        updatePlaybackState()
    }

    private fun updatePlaybackState() {
        val state = if (isPlaying()) PlaybackStateCompat.STATE_PLAYING else PlaybackStateCompat.STATE_PAUSED
        mediaSession?.setPlaybackState(
            PlaybackStateCompat.Builder()
                .setActions(
                    PlaybackStateCompat.ACTION_PLAY or
                        PlaybackStateCompat.ACTION_PAUSE or
                        PlaybackStateCompat.ACTION_PLAY_PAUSE or
                        PlaybackStateCompat.ACTION_SKIP_TO_NEXT or
                        PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackStateCompat.ACTION_SEEK_TO or
                        PlaybackStateCompat.ACTION_STOP
                )
                .setState(state, positionMs().toLong(), if (isPlaying()) 1.0f else 0.0f)
                .build()
        )
    }

    private fun updateMediaStateAndNotif() {
        updatePlaybackState()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIF_ID, buildNotification())
        VoidSoundPlayerWidget.updateAll(applicationContext)
    }

    private fun servicePending(action: String, reqCode: Int): PendingIntent {
        val i = Intent(this, VoidAudioService::class.java).apply { this.action = action }
        return PendingIntent.getService(this, reqCode, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            action = "com.tw1st.void_space.LAUNCH_sound"
            putExtra("launch_target", "sound")
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
        }
        val contentPi = PendingIntent.getActivity(this, 90, openIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val playing = isPlaying()

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(currentTitle)
            .setContentText("Void Sound • Tap to open")
            .setSmallIcon(R.drawable.ic_widget_sound)
            .setContentIntent(contentPi)
            .setOngoing(playing)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .addAction(android.R.drawable.ic_media_previous, "Prev", servicePending(ACTION_PREV, 91))
            .addAction(
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (playing) "Pause" else "Play",
                servicePending(ACTION_TOGGLE, 92)
            )
            .addAction(android.R.drawable.ic_media_next, "Next", servicePending(ACTION_NEXT, 93))
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop", servicePending(ACTION_STOP, 94))
            .setStyle(
                androidx.media.app.NotificationCompat.MediaStyle()
                    .setMediaSession(mediaSession?.sessionToken)
                    .setShowActionsInCompactView(0, 1, 2)
            )
            .build()
    }

    override fun onDestroy() {
        unregisterReceiver(noisyReceiver)
        stopPlayback()
        mediaSession?.isActive = false
        mediaSession?.release()
        super.onDestroy()
    }
}
