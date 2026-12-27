package com.tw1st.void_space

import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.drawable.BitmapDrawable
import android.graphics.pdf.PdfRenderer
import android.location.LocationManager
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.audiofx.LoudnessEnhancer
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import java.net.Inet4Address
import java.net.NetworkInterface
import android.util.Rational
import android.webkit.MimeTypeMap
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.Locale

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.tw1st.void_space/native"
    private val FFT_CHANNEL = "com.tw1st.void_space/fft"
    private var methodChannel: MethodChannel? = null
    private var pendingLaunchTarget: String? = null
    private var introPlayer: MediaPlayer? = null
    private var videoLoudnessEnhancer: LoudnessEnhancer? = null
    @Volatile private var isVideoPlayingForPip = false
    private val thumbSemaphore = Semaphore(3)

    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    // PDF & TTS (Void Reader / Mah Reader Engine)
    private var pdfPfd: ParcelFileDescriptor? = null
    private var pdfRenderer: PdfRenderer? = null
    private var pdfBoxDoc: PDDocument? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    // Void Transfer Native Wi-Fi / Hotspot / NSD / QR
    private var multicastLock: WifiManager.MulticastLock? = null
    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var hotspotNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var nsdManager: NsdManager? = null
    private var nsdRegListener: NsdManager.RegistrationListener? = null
    private var nsdDiscListener: NsdManager.DiscoveryListener? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private val REQ_QR_SCAN = 7781

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingLaunchTarget = extractTargetFromIntent(intent)
        try {
            PDFBoxResourceLoader.init(applicationContext)
        } catch (_: Exception) {}
        tts = TextToSpeech(applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                tts?.language = Locale.US
                ttsReady = true
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val target = extractTargetFromIntent(intent)
        if (target != null) {
            pendingLaunchTarget = target
            methodChannel?.invokeMethod("onLaunchTarget", target)
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (isVideoPlayingForPip && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build()
                enterPictureInPictureMode(params)
            } catch (_: Exception) {}
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        methodChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_QR_SCAN) {
            val res = pendingQrResult
            pendingQrResult = null
            if (resultCode == RESULT_OK) {
                res?.success(data?.getStringExtra("qr_text"))
            } else {
                res?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        stopIntroAudio()
        try {
            videoLoudnessEnhancer?.enabled = false
            videoLoudnessEnhancer?.release()
        } catch (_: Exception) {}
        videoLoudnessEnhancer = null
        VoidAudioService.onFftListener = null
        releaseMulticastLock()
        stopLocalHotspot()
        disconnectHotspotNetwork()
        nsdStopAll()
        closePdf()
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FFT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    VoidAudioService.onFftListener = { bands ->
                        try { events?.success(bands) } catch (_: Exception) {}
                    }
                }
                override fun onCancel(arguments: Any?) {
                    VoidAudioService.onFftListener = null
                }
            }
        )
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                // --- Widget Launch Target ---
                "getLaunchTarget" -> {
                    val t = pendingLaunchTarget
                    pendingLaunchTarget = null
                    result.success(t)
                }

                // --- File Open / Share ---
                "openWith" -> {
                    val path = call.argument<String>("path")
                    val showChooser = call.argument<Boolean>("chooser") ?: true
                    if (path == null) {
                        result.error("NO_PATH", "File path is required", null)
                    } else {
                        try {
                            openFileExternal(path, showChooser)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_ERR", e.message, null)
                        }
                    }
                }
                "shareFile" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("NO_PATH", "File path is required", null)
                    } else {
                        try {
                            shareFilesExternal(listOf(path))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_ERR", e.message, null)
                        }
                    }
                }
                "shareFiles" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    if (paths.isEmpty()) {
                        result.error("NO_PATH", "Paths required", null)
                    } else {
                        try {
                            shareFilesExternal(paths)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_ERR", e.message, null)
                        }
                    }
                }
                "shareAppApk" -> {
                    ioScope.launch {
                        try {
                            val srcApk = File(applicationInfo.sourceDir)
                            val outApk = File(cacheDir, "VoidSpace_v0.14.apk")
                            srcApk.copyTo(outApk, overwrite = true)
                            withContext(Dispatchers.Main) {
                                shareFilesExternal(listOf(outApk.absolutePath))
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            withContext(Dispatchers.Main) { result.error("APK_SHARE_ERR", e.message, null) }
                        }
                    }
                }

                // --- Void Transfer Native Wi-Fi / Multicast / Hotspot / NSD ---
                "acquireMulticastLock" -> {
                    acquireMulticastLock()
                    result.success(true)
                }
                "releaseMulticastLock" -> {
                    releaseMulticastLock()
                    result.success(true)
                }
                "getNetworkAddresses" -> {
                    result.success(getNetworkAddressesInfo())
                }
                "openWifiPanel" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            Intent(Settings.Panel.ACTION_WIFI)
                        } else {
                            Intent(Settings.ACTION_WIFI_SETTINGS)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "startLocalHotspot" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(mapOf("ok" to false, "error" to "Requires Android 8.0+"))
                    } else {
                        startLocalOnlyHotspot(result)
                    }
                }
                "stopLocalHotspot" -> {
                    stopLocalHotspot()
                    result.success(true)
                }
                "nsdRegister" -> {
                    val name = call.argument<String>("name") ?: "VoidSpace"
                    val port = call.argument<Int>("port") ?: 45455
                    nsdRegisterService(name, port)
                    result.success(true)
                }
                "nsdDiscover" -> {
                    nsdDiscoverServices()
                    result.success(true)
                }
                "nsdStop" -> {
                    nsdStopAll()
                    result.success(true)
                }
                "isWifiEnabled" -> {
                    val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                    result.success(wm.isWifiEnabled)
                }
                "isLocationEnabled" -> {
                    val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
                    val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        lm.isLocationEnabled
                    } else {
                        lm.isProviderEnabled(LocationManager.GPS_PROVIDER) || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
                    }
                    result.success(enabled)
                }
                "openLocationSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "openAppSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "connectToHotspot" -> {
                    val ssid = call.argument<String>("ssid") ?: ""
                    val pass = call.argument<String>("password") ?: ""
                    connectToHotspotNetwork(ssid, pass, result)
                }
                "disconnectHotspotNetwork" -> {
                    disconnectHotspotNetwork()
                    result.success(true)
                }
                "scanQrCode" -> {
                    pendingQrResult = result
                    @Suppress("DEPRECATION")
                    startActivityForResult(Intent(this, VoidQrScannerActivity::class.java), REQ_QR_SCAN)
                }

                // --- Storage Info ---
                "getStorageInfo" -> {
                    val path = call.argument<String>("path") ?: Environment.getExternalStorageDirectory().absolutePath
                    try {
                        val stat = StatFs(path)
                        val total = stat.totalBytes
                        val free = stat.availableBytes
                        result.success(mapOf("total" to total, "free" to free, "used" to (total - free)))
                    } catch (_: Exception) {
                        result.success(mapOf("total" to 0L, "free" to 0L, "used" to 0L))
                    }
                }
                "getExternalRoots" -> {
                    val roots = mutableListOf<String>()
                    roots.add(Environment.getExternalStorageDirectory().absolutePath)
                    for (dir in getExternalFilesDirs(null)) {
                        if (dir != null) {
                            val idx = dir.absolutePath.indexOf("/Android/data")
                            if (idx > 0) {
                                val root = dir.absolutePath.substring(0, idx)
                                if (!roots.contains(root) && File(root).exists()) roots.add(root)
                            }
                        }
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        try {
                            val sm = getSystemService(Context.STORAGE_SERVICE) as android.os.storage.StorageManager
                            for (vol in sm.storageVolumes) {
                                val d = vol.directory
                                if (d != null && d.exists() && d.canRead() && !roots.contains(d.absolutePath)) {
                                    roots.add(d.absolutePath)
                                }
                            }
                        } catch (_: Exception) {}
                    }
                    result.success(roots)
                }

                // --- Brightness & Volume ---
                "getBrightness" -> {
                    val lp = window.attributes
                    result.success((if (lp.screenBrightness < 0f) 0.5f else lp.screenBrightness).toDouble())
                }
                "setBrightness" -> {
                    val value = (call.argument<Double>("value") ?: 0.5).toFloat().coerceIn(0.01f, 1.0f)
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = value
                        window.attributes = lp
                    }
                    result.success(true)
                }
                "resetBrightness" -> {
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = -1.0f
                        window.attributes = lp
                    }
                    result.success(true)
                }
                "getVolume" -> {
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    result.success(am.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max.toDouble())
                }
                "setVolume" -> {
                    val value = (call.argument<Double>("value") ?: 0.5).coerceIn(0.0, 1.0)
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    am.setStreamVolume(AudioManager.STREAM_MUSIC, (value * max).toInt().coerceIn(0, max), 0)
                    result.success(true)
                }

                // --- Picture-in-Picture (Void Vision Floating Window & Auto-PiP) + Keep Screen On + Intro Audio ---
                "setVideoPlayingState" -> {
                    val playing = call.argument<Boolean>("playing") ?: false
                    isVideoPlayingForPip = playing
                    runOnUiThread {
                        if (playing) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "setKeepScreenOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "playIntroAudio" -> {
                    playIntroAudio { result.success(true) }
                }
                "stopIntroAudio" -> {
                    stopIntroAudio()
                    result.success(true)
                }
                "setVideoAudioBoost" -> {
                    val percent = (call.argument<Int>("boostPercent") ?: 100).coerceIn(100, 200)
                    try {
                        if (percent <= 100) {
                            videoLoudnessEnhancer?.enabled = false
                        } else {
                            if (videoLoudnessEnhancer == null) {
                                videoLoudnessEnhancer = LoudnessEnhancer(0)
                            }
                            val gainMb = (percent - 100) * 15 // up to +1500 mB (+15 dB)
                            videoLoudnessEnhancer?.setTargetGain(gainMb)
                            videoLoudnessEnhancer?.enabled = true
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "pinHomeShortcut" -> {
                    val target = call.argument<String>("target") ?: ""
                    val label = call.argument<String>("label") ?: "Void Space"
                    val ok = pinSubsystemShortcut(target, label)
                    result.success(ok)
                }
                "enterPip" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational(16, 9))
                                .build()
                            enterPictureInPictureMode(params)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }

                // --- Device Lock (Biometric / Pattern / PIN / Password) ---
                "canAuthenticateDevice" -> {
                    val bm = BiometricManager.from(this)
                    val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL
                    val can = bm.canAuthenticate(authenticators) == BiometricManager.BIOMETRIC_SUCCESS
                    result.success(can)
                }
                "getAvailableLockTypes" -> {
                    val bm = BiometricManager.from(this)
                    val hasBio = bm.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_WEAK) == BiometricManager.BIOMETRIC_SUCCESS
                    val hasCred = bm.canAuthenticate(BiometricManager.Authenticators.DEVICE_CREDENTIAL) == BiometricManager.BIOMETRIC_SUCCESS
                    result.success(mapOf("biometric" to hasBio, "credential" to hasCred))
                }
                "authenticateDevice" -> {
                    val title = call.argument<String>("title") ?: "Unlock Void Space"
                    val subtitle = call.argument<String>("subtitle") ?: "Use your device fingerprint, face, PIN, or pattern"
                    val lockType = call.argument<String>("lockType") ?: "any"
                    runOnUiThread {
                        val executor = ContextCompat.getMainExecutor(this)
                        val prompt = BiometricPrompt(this, executor, object : BiometricPrompt.AuthenticationCallback() {
                            override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                                result.success(true)
                            }
                            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                                result.success(false)
                            }
                        })
                        val builder = BiometricPrompt.PromptInfo.Builder()
                            .setTitle(title)
                            .setSubtitle(subtitle)
                        when (lockType) {
                            "biometric" -> {
                                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK)
                                builder.setNegativeButtonText("Cancel")
                            }
                            "credential" -> {
                                builder.setAllowedAuthenticators(BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                            }
                            else -> {
                                builder.setAllowedAuthenticators(
                                    BiometricManager.Authenticators.BIOMETRIC_WEAK or
                                        BiometricManager.Authenticators.DEVICE_CREDENTIAL
                                )
                            }
                        }
                        try {
                            prompt.authenticate(builder.build())
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }

                // --- Fast MediaStore Queries (Instant Void Vision & Void Sound) ---
                "queryMediaVideos" -> {
                    ioScope.launch {
                        val list = queryMediaStore(true)
                        withContext(Dispatchers.Main) { result.success(list) }
                    }
                }
                "queryMediaAudio" -> {
                    ioScope.launch {
                        val list = queryMediaStore(false)
                        withContext(Dispatchers.Main) { result.success(list) }
                    }
                }

                // --- Real APK App Icon Extractor (throttled + cache-bounded) ---
                "getApkIcon" -> {
                    val apkPath = call.argument<String>("path")
                    if (apkPath == null) {
                        result.success(null)
                    } else {
                        ioScope.launch {
                            val iconPath = thumbSemaphore.withPermit { extractApkIcon(apkPath) }
                            withContext(Dispatchers.Main) { result.success(iconPath) }
                        }
                    }
                }

                // --- Video Thumbnail Cache (throttled + cache-bounded) ---
                "getVideoThumbnail" -> {
                    val videoPath = call.argument<String>("path")
                    if (videoPath == null) {
                        result.success(null)
                    } else {
                        ioScope.launch {
                            val thumbPath = thumbSemaphore.withPermit { generateVideoThumb(videoPath) }
                            withContext(Dispatchers.Main) { result.success(thumbPath) }
                        }
                    }
                }

                // --- Background Audio Service (Void Sound) ---
                "audioPlay" -> {
                    val list = call.argument<List<String>>("playlist") ?: emptyList()
                    val index = call.argument<Int>("index") ?: 0
                    val seekMs = call.argument<Int>("seekMs") ?: 0
                    val i = Intent(this, VoidAudioService::class.java).apply {
                        action = VoidAudioService.ACTION_PLAY
                        putStringArrayListExtra("playlist", ArrayList(list))
                        putExtra("index", index)
                        putExtra("seekMs", seekMs)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(i)
                    } else {
                        startService(i)
                    }
                    result.success(true)
                }
                "audioToggle" -> {
                    startService(Intent(this, VoidAudioService::class.java).apply { action = VoidAudioService.ACTION_TOGGLE })
                    result.success(true)
                }
                "audioNext" -> {
                    startService(Intent(this, VoidAudioService::class.java).apply { action = VoidAudioService.ACTION_NEXT })
                    result.success(true)
                }
                "audioPrev" -> {
                    startService(Intent(this, VoidAudioService::class.java).apply { action = VoidAudioService.ACTION_PREV })
                    result.success(true)
                }
                "audioSeek" -> {
                    val pos = call.argument<Int>("seekMs") ?: 0
                    startService(Intent(this, VoidAudioService::class.java).apply {
                        action = VoidAudioService.ACTION_SEEK
                        putExtra("seekMs", pos)
                    })
                    result.success(true)
                }
                "audioStop" -> {
                    startService(Intent(this, VoidAudioService::class.java).apply { action = VoidAudioService.ACTION_STOP })
                    result.success(true)
                }
                "audioSetModes" -> {
                    val modeArg = call.argument<Int>("loopMode")
                    val legacyLoop = call.argument<Boolean>("loop") ?: false
                    VoidAudioService.loopMode = (modeArg ?: if (legacyLoop) 2 else 0).coerceIn(0, 2)
                    val newShuffle = call.argument<Boolean>("shuffle") ?: false
                    val shuffleChanged = (newShuffle != VoidAudioService.isShuffleOn)
                    VoidAudioService.isShuffleOn = newShuffle
                    if (newShuffle && shuffleChanged) {
                        VoidAudioService.rebuildShuffleDeck(VoidAudioService.currentIndex)
                    }
                    try { if (VoidAudioService.isPrepared) VoidAudioService.mediaPlayer?.isLooping = (VoidAudioService.loopMode == 2) } catch (_: Exception) {}
                    result.success(true)
                }
                "audioGetEmbeddedArt" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.success(null)
                    } else {
                        ioScope.launch {
                            var outPath: String? = null
                            try {
                                val hash = path.hashCode().toUInt().toString(16)
                                val cacheFile = File(cacheDir, "art_$hash.jpg")
                                if (cacheFile.exists() && cacheFile.length() > 0L) {
                                    outPath = cacheFile.absolutePath
                                } else {
                                    val mmr = MediaMetadataRetriever()
                                    mmr.setDataSource(path)
                                    val artBytes = mmr.embeddedPicture
                                    mmr.release()
                                    if (artBytes != null && artBytes.isNotEmpty()) {
                                        FileOutputStream(cacheFile).use { it.write(artBytes) }
                                        outPath = cacheFile.absolutePath
                                    }
                                }
                            } catch (_: Exception) {}
                            withContext(Dispatchers.Main) { result.success(outPath) }
                        }
                    }
                }
                "audioAddToQueue" -> {
                    val path = call.argument<String>("path")
                    val playNext = call.argument<Boolean>("playNext") ?: false
                    if (path != null) VoidAudioService.addToQueue(path, playNext)
                    result.success(true)
                }
                "audioGetQueue" -> {
                    result.success(VoidAudioService.upNextQueue.toList())
                }
                "audioRemoveFromQueue" -> {
                    val idx = call.argument<Int>("index") ?: -1
                    VoidAudioService.removeFromQueue(idx)
                    result.success(true)
                }
                "audioClearQueue" -> {
                    VoidAudioService.clearQueue()
                    result.success(true)
                }
                "audioStatus" -> {
                    result.success(mapOf(
                        "path" to VoidAudioService.currentPath,
                        "title" to VoidAudioService.currentTitle,
                        "index" to VoidAudioService.currentIndex,
                        "isPlaying" to VoidAudioService.isPlaying(),
                        "positionMs" to VoidAudioService.positionMs(),
                        "durationMs" to VoidAudioService.durationMs(),
                        "loop" to (VoidAudioService.loopMode > 0),
                        "loopMode" to VoidAudioService.loopMode,
                        "shuffle" to VoidAudioService.isShuffleOn,
                        "playlistSize" to VoidAudioService.playlist.size,
                        "playlist" to VoidAudioService.playlist.toList(),
                        "playedHistory" to VoidAudioService.playedHistory.toList(),
                        "queueSize" to VoidAudioService.upNextQueue.size,
                        "fft" to VoidAudioService.fftBands.toList()
                    ))
                }
                "audioGetEq" -> {
                    result.success(mapOf(
                        "enabled" to VoidAudioService.eqEnabled,
                        "preset" to VoidAudioService.eqPreset,
                        "bands" to VoidAudioService.eqBandsMb.toList(),
                        "bassBoost" to VoidAudioService.bassBoostStrength,
                        "virtualizer" to VoidAudioService.virtualizerStrength
                    ))
                }
                "audioSetEq" -> {
                    VoidAudioService.eqEnabled = call.argument<Boolean>("enabled") ?: false
                    VoidAudioService.eqPreset = call.argument<String>("preset") ?: "Flat"
                    val bandsList = call.argument<List<Int>>("bands")
                    if (bandsList != null && bandsList.size >= 5) {
                        VoidAudioService.eqBandsMb = IntArray(5) { bandsList[it] }
                    }
                    VoidAudioService.bassBoostStrength = (call.argument<Int>("bassBoost") ?: 0).coerceIn(0, 1000)
                    VoidAudioService.virtualizerStrength = (call.argument<Int>("virtualizer") ?: 0).coerceIn(0, 1000)
                    VoidAudioService.applyAudioEffects()
                    result.success(true)
                }

                // --- PDF & TTS Engine (Void Reader / Mah Reader) ---
                "pdfOpen" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("NO_PATH", "Path required", null)
                    } else {
                        ioScope.launch {
                            try {
                                val count = openPdf(path)
                                withContext(Dispatchers.Main) { result.success(count) }
                            } catch (e: Exception) {
                                withContext(Dispatchers.Main) { result.error("PDF_ERR", e.message, null) }
                            }
                        }
                    }
                }
                "pdfRenderPage" -> {
                    val pageIdx = call.argument<Int>("page") ?: 0
                    val theme = call.argument<String>("theme") ?: "dark"
                    ioScope.launch {
                        try {
                            val bytes = renderPdfPage(pageIdx, theme)
                            withContext(Dispatchers.Main) { result.success(bytes) }
                        } catch (e: Exception) {
                            withContext(Dispatchers.Main) { result.error("RENDER_ERR", e.message, null) }
                        }
                    }
                }
                "pdfExtractText" -> {
                    val pageIdx = call.argument<Int>("page") ?: 0
                    ioScope.launch {
                        val txt = extractPdfText(pageIdx)
                        withContext(Dispatchers.Main) { result.success(txt) }
                    }
                }
                "pdfClose" -> {
                    closePdf()
                    result.success(true)
                }
                "ttsSpeak" -> {
                    val text = call.argument<String>("text") ?: ""
                    val rate = (call.argument<Double>("rate") ?: 1.0).toFloat().coerceIn(0.5f, 2.5f)
                    if (ttsReady && text.isNotBlank()) {
                        tts?.setSpeechRate(rate)
                        tts?.speak(text.take(3800), TextToSpeech.QUEUE_FLUSH, null, "void_reader_page")
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "ttsStop" -> {
                    tts?.stop()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun queryMediaStore(isVideo: Boolean): List<Map<String, Any>> {
        val list = mutableListOf<Map<String, Any>>()
        val uri = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED
        )
        val sortOrder = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
        try {
            contentResolver.query(uri, projection, null, null, sortOrder)?.use { cursor ->
                val dataCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                val nameCol = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val sizeCol = cursor.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val modCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
                while (cursor.moveToNext()) {
                    val path = if (dataCol >= 0) cursor.getString(dataCol) else null
                    if (path.isNullOrEmpty() || !File(path).exists()) continue
                    val name = (if (nameCol >= 0) cursor.getString(nameCol) else null) ?: File(path).name
                    val size = if (sizeCol >= 0) cursor.getLong(sizeCol) else File(path).length()
                    val modSec = if (modCol >= 0) cursor.getLong(modCol) else (File(path).lastModified() / 1000L)
                    list.add(mapOf(
                        "path" to path,
                        "name" to name,
                        "size" to size,
                        "modifiedMs" to (modSec * 1000L)
                    ))
                }
            }
        } catch (_: Exception) {}
        return list
    }

    private fun extractApkIcon(apkPath: String): String? {
        val cacheDir = File(cacheDir, "apkicons")
        if (!cacheDir.exists()) cacheDir.mkdirs()
        val key = apkPath.hashCode().toUInt().toString(16)
        val out = File(cacheDir, "apk_$key.png")
        if (out.exists() && out.length() > 0) return out.absolutePath

        return try {
            val pm = packageManager
            val pkgInfo = pm.getPackageArchiveInfo(apkPath, 0) ?: return null
            val appInfo = pkgInfo.applicationInfo ?: return null
            appInfo.sourceDir = apkPath
            appInfo.publicSourceDir = apkPath
            val drawable = appInfo.loadIcon(pm) ?: return null
            val bmp = if (drawable is BitmapDrawable && drawable.bitmap != null) {
                drawable.bitmap
            } else {
                val w = drawable.intrinsicWidth.coerceIn(64, 144)
                val h = drawable.intrinsicHeight.coerceIn(64, 144)
                val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                val c = Canvas(b)
                drawable.setBounds(0, 0, c.width, c.height)
                drawable.draw(c)
                b
            }
            FileOutputStream(out).use { bmp.compress(Bitmap.CompressFormat.PNG, 95, it) }
            out.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun pruneCacheDir(dir: File, maxBytes: Long = 50L * 1024L * 1024L) {
        try {
            val files = dir.listFiles() ?: return
            var total = files.sumOf { it.length() }
            if (total <= maxBytes) return
            files.sortBy { it.lastModified() }
            for (f in files) {
                if (total <= maxBytes * 7 / 10) break
                val sz = f.length()
                if (f.delete()) total -= sz
            }
        } catch (_: Exception) {}
    }

    private fun generateVideoThumb(videoPath: String): String? {
        val cacheDir = File(cacheDir, "vthumbs")
        if (!cacheDir.exists()) cacheDir.mkdirs()
        pruneCacheDir(cacheDir)
        val key = videoPath.hashCode().toUInt().toString(16)
        val out = File(cacheDir, "vt_$key.jpg")
        if (out.exists() && out.length() > 0) return out.absolutePath

        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(videoPath)
            val bmp = retriever.getFrameAtTime(1_500_000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: retriever.frameAtTime
            if (bmp != null) {
                val scaled = Bitmap.createScaledBitmap(bmp, 320, (320f * bmp.height / bmp.width.coerceAtLeast(1)).toInt().coerceAtLeast(180), true)
                FileOutputStream(out).use { scaled.compress(Bitmap.CompressFormat.JPEG, 78, it) }
                bmp.recycle()
                scaled.recycle()
                out.absolutePath
            } else null
        } catch (_: Exception) {
            null
        } finally {
            try { retriever.release() } catch (_: Exception) {}
        }
    }

    private fun openPdf(path: String): Int {
        closePdf()
        val file = File(path)
        pdfPfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pdfRenderer = PdfRenderer(pdfPfd!!)
        try {
            pdfBoxDoc = PDDocument.load(file)
        } catch (_: Exception) {
            pdfBoxDoc = null
        }
        return pdfRenderer!!.pageCount
    }

    private fun renderPdfPage(pageIndex: Int, theme: String): ByteArray {
        val r = pdfRenderer ?: throw IllegalStateException("PDF not open")
        val page = synchronized(r) { r.openPage(pageIndex.coerceIn(0, r.pageCount - 1)) }
        val targetW = 1080
        val scale = targetW.toFloat() / page.width.coerceAtLeast(1).toFloat()
        val targetH = (page.height * scale).toInt().coerceAtLeast(100)
        val raw = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
        raw.eraseColor(Color.WHITE)
        synchronized(r) {
            page.render(raw, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            page.close()
        }

        val finalBmp = when (theme) {
            "dark" -> {
                val out = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(out)
                val paint = Paint()
                val inv = ColorMatrix(floatArrayOf(
                    -1f, 0f, 0f, 0f, 240f,
                    0f, -1f, 0f, 0f, 240f,
                    0f, 0f, -1f, 0f, 240f,
                    0f, 0f, 0f, 1f, 0f
                ))
                paint.colorFilter = ColorMatrixColorFilter(inv)
                canvas.drawBitmap(raw, 0f, 0f, paint)
                raw.recycle()
                out
            }
            "sepia" -> {
                val out = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(out)
                val paint = Paint()
                val sepia = ColorMatrix(floatArrayOf(
                    0.96f, 0f, 0f, 0f, 0f,
                    0f, 0.90f, 0f, 0f, 0f,
                    0f, 0f, 0.78f, 0f, 0f,
                    0f, 0f, 0f, 1f, 0f
                ))
                paint.colorFilter = ColorMatrixColorFilter(sepia)
                canvas.drawBitmap(raw, 0f, 0f, paint)
                raw.recycle()
                out
            }
            else -> raw
        }

        val baos = ByteArrayOutputStream()
        finalBmp.compress(Bitmap.CompressFormat.JPEG, 86, baos)
        finalBmp.recycle()
        return baos.toByteArray()
    }

    private fun extractPdfText(pageIndex: Int): String {
        val doc = pdfBoxDoc ?: return ""
        return try {
            val stripper = PDFTextStripper()
            stripper.startPage = pageIndex + 1
            stripper.endPage = pageIndex + 1
            stripper.sortByPosition = true
            stripper.getText(doc) ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun closePdf() {
        try { pdfBoxDoc?.close() } catch (_: Exception) {}
        try { pdfRenderer?.close() } catch (_: Exception) {}
        try { pdfPfd?.close() } catch (_: Exception) {}
        pdfBoxDoc = null
        pdfRenderer = null
        pdfPfd = null
    }

    private fun getMimeType(file: File): String {
        val ext = file.extension.lowercase()
        if (ext == "apk") return "application/vnd.android.package-archive"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
    }

    private fun openFileExternal(path: String, showChooser: Boolean) {
        val file = File(path)
        val uri = FileProvider.getUriForFile(this, "${packageName}.fileprovider", file)
        val mime = getMimeType(file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (showChooser && file.extension.lowercase() != "apk") {
            startActivity(Intent.createChooser(intent, "Open with"))
        } else {
            startActivity(intent)
        }
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                multicastLock = wm.createMulticastLock("void_space_radar").apply { setReferenceCounted(false) }
            }
            if (multicastLock?.isHeld == false) multicastLock?.acquire()
        } catch (_: Exception) {}
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Exception) {}
    }

    private fun getNetworkAddressesInfo(): Map<String, Any> {
        var bestIp = ""
        val broadcasts = mutableSetOf<String>()
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            while (ifaces.hasMoreElements()) {
                val iface = ifaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                val n = iface.name.lowercase()
                val isWifiOrAp = n.contains("wlan") || n.contains("ap") || n.contains("swlan") || n.contains("wifi") || n.contains("p2p")
                for (ia in iface.interfaceAddresses) {
                    val addr = ia.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (ip.startsWith("169.254")) continue
                        if (isWifiOrAp || bestIp.isEmpty()) bestIp = ip
                        ia.broadcast?.hostAddress?.let { broadcasts.add(it) }
                    }
                }
            }
        } catch (_: Exception) {}
        broadcasts.add("255.255.255.255")
        return mapOf("ip" to bestIp, "broadcasts" to broadcasts.toList())
    }

    @Suppress("MissingPermission")
    private fun startLocalOnlyHotspot(result: MethodChannel.Result) {
        try {
            stopLocalHotspot()
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                wm.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation?) {
                        hotspotReservation = reservation
                        val ssid = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            reservation?.softApConfiguration?.ssid ?: "VoidSpaceHotspot"
                        } else {
                            @Suppress("DEPRECATION")
                            reservation?.wifiConfiguration?.SSID ?: "VoidSpaceHotspot"
                        }
                        val pass = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            reservation?.softApConfiguration?.passphrase ?: ""
                        } else {
                            @Suppress("DEPRECATION")
                            reservation?.wifiConfiguration?.preSharedKey ?: ""
                        }
                        Handler(Looper.getMainLooper()).postDelayed({
                            val net = getNetworkAddressesInfo()
                            result.success(mapOf("ok" to true, "ssid" to ssid, "password" to pass, "ip" to (net["ip"] ?: "")))
                        }, 600)
                    }
                    override fun onFailed(reason: Int) {
                        result.success(mapOf("ok" to false, "error" to "Hotspot start failed (code $reason). Turn off existing Hotspot/Wi-Fi or grant Nearby Wi-Fi permission."))
                    }
                }, Handler(Looper.getMainLooper()))
            }
        } catch (e: Exception) {
            result.success(mapOf("ok" to false, "error" to (e.message ?: "Hotspot error")))
        }
    }

    private fun stopLocalHotspot() {
        try {
            hotspotReservation?.close()
        } catch (_: Exception) {}
        hotspotReservation = null
    }

    private fun connectToHotspotNetwork(ssid: String, pass: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(mapOf("ok" to false, "error" to "Auto-join requires Android 10+. Connect manually to $ssid."))
            return
        }
        try {
            disconnectHotspotNetwork()
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val specBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
            if (pass.isNotEmpty()) {
                specBuilder.setWpa2Passphrase(pass)
            }
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specBuilder.build())
                .build()

            var replied = false
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    cm.bindProcessToNetwork(network)
                    if (!replied) {
                        replied = true
                        runOnUiThread { result.success(mapOf("ok" to true, "ssid" to ssid)) }
                    }
                }
                override fun onUnavailable() {
                    if (!replied) {
                        replied = true
                        runOnUiThread { result.success(mapOf("ok" to false, "error" to "Connection cancelled or unavailable")) }
                    }
                }
            }
            hotspotNetworkCallback = cb
            cm.requestNetwork(request, cb)
        } catch (e: Exception) {
            result.success(mapOf("ok" to false, "error" to (e.message ?: "Failed to connect")))
        }
    }

    private fun disconnectHotspotNetwork() {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.bindProcessToNetwork(null)
            hotspotNetworkCallback?.let { cm.unregisterNetworkCallback(it) }
        } catch (_: Exception) {}
        hotspotNetworkCallback = null
    }

    private fun nsdRegisterService(name: String, port: Int) {
        try {
            nsdStopAll()
            val mgr = getSystemService(Context.NSD_SERVICE) as NsdManager
            nsdManager = mgr
            val info = NsdServiceInfo().apply {
                serviceName = name
                serviceType = "_voidspace._tcp."
                setPort(port)
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {}
                override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
                override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
            }
            nsdRegListener = listener
            mgr.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {}
    }

    private fun nsdDiscoverServices() {
        try {
            nsdStopAll()
            val mgr = getSystemService(Context.NSD_SERVICE) as NsdManager
            nsdManager = mgr
            val listener = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(regType: String) {}
                override fun onServiceFound(service: NsdServiceInfo) {
                    if (service.serviceType.contains("_voidspace")) {
                        try {
                            @Suppress("DEPRECATION")
                            mgr.resolveService(service, object : NsdManager.ResolveListener {
                                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                                override fun onServiceResolved(resolved: NsdServiceInfo) {
                                    @Suppress("DEPRECATION")
                                    val host = resolved.host?.hostAddress ?: return
                                    val port = resolved.port
                                    val sName = resolved.serviceName
                                    runOnUiThread {
                                        methodChannel?.invokeMethod("onNsdPeer", mapOf("name" to sName, "ip" to host, "port" to port))
                                    }
                                }
                            })
                        } catch (_: Exception) {}
                    }
                }
                override fun onServiceLost(service: NsdServiceInfo) {}
                override fun onDiscoveryStopped(serviceType: String) {}
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            }
            nsdDiscListener = listener
            mgr.discoverServices("_voidspace._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {}
    }

    private fun nsdStopAll() {
        try { nsdRegListener?.let { nsdManager?.unregisterService(it) } } catch (_: Exception) {}
        try { nsdDiscListener?.let { nsdManager?.stopServiceDiscovery(it) } } catch (_: Exception) {}
        nsdRegListener = null
        nsdDiscListener = null
    }

    private fun shareFilesExternal(paths: List<String>) {
        if (paths.size == 1) {
            val file = File(paths.first())
            val uri = FileProvider.getUriForFile(this, "${packageName}.fileprovider", file)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = getMimeType(file)
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Share via"))
        } else {
            val uris = ArrayList<Uri>()
            for (p in paths) {
                val f = File(p)
                if (f.exists() && f.isFile) {
                    uris.add(FileProvider.getUriForFile(this, "${packageName}.fileprovider", f))
                }
            }
            if (uris.isEmpty()) return
            val intent = Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                type = "*/*"
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "Share ${uris.size} files via"))
        }
    }

    private fun playIntroAudio(onStarted: () -> Unit) {
        runOnUiThread {
            try {
                stopIntroAudio()
                val mp = MediaPlayer().apply {
                    setAudioAttributes(
                        android.media.AudioAttributes.Builder()
                            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    val afd = resources.openRawResourceFd(R.raw.twist_intro_audio)
                    setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                    afd.close()
                    prepare()
                    setOnCompletionListener {
                        try { it.release() } catch (_: Exception) {}
                        if (introPlayer === it) introPlayer = null
                    }
                    start()
                }
                introPlayer = mp
            } catch (e: Exception) {
                android.util.Log.w("VoidSpace", "Intro audio failed", e)
            }
            onStarted()
        }
    }

    private fun stopIntroAudio() {
        runOnUiThread {
            try {
                introPlayer?.let { mp ->
                    try {
                        if (mp.isPlaying) mp.stop()
                    } catch (_: Exception) {}
                    try {
                        mp.release()
                    } catch (_: Exception) {}
                }
            } catch (_: Exception) {}
            introPlayer = null
        }
    }

    private fun pinSubsystemShortcut(target: String, label: String): Boolean {
        return try {
            if (!ShortcutManagerCompat.isRequestPinShortcutSupported(this)) return false
            val iconRes = when (target) {
                "vision" -> R.drawable.ic_widget_vision
                "sound" -> R.drawable.ic_widget_sound
                "reader" -> R.drawable.ic_widget_reader
                "transfer" -> R.drawable.ic_widget_transfer
                "editor" -> R.drawable.ic_widget_editor
                else -> R.mipmap.ic_launcher
            }
            val launchIntent = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                putExtra("launch_target", target)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val info = ShortcutInfoCompat.Builder(this, "void_shortcut_$target")
                .setShortLabel(label)
                .setLongLabel(label)
                .setIcon(IconCompat.createWithResource(this, iconRes))
                .setIntent(launchIntent)
                .build()
            ShortcutManagerCompat.requestPinShortcut(this, info, null)
        } catch (_: Exception) {
            false
        }
    }

    private fun extractTargetFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        val widgetTarget = intent.getStringExtra("launch_target")
        if (!widgetTarget.isNullOrBlank()) return widgetTarget

        if (intent.action == Intent.ACTION_VIEW) {
            val uri = intent.data ?: return null
            val resolved = resolveExternalUriToPath(uri, intent.type)
            if (!resolved.isNullOrBlank()) {
                return "open_file:$resolved"
            }
        }
        return null
    }

    private fun resolveExternalUriToPath(uri: Uri, fallbackMime: String?): String? {
        try {
            if (uri.scheme.equals("file", ignoreCase = true)) {
                val p = uri.path
                if (!p.isNullOrBlank() && File(p).exists()) return p
            }

            if (uri.scheme.equals("content", ignoreCase = true)) {
                // 1) Try direct filesystem path if provider exposes _data and file is readable
                try {
                    contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            val col = c.getColumnIndex(MediaStore.MediaColumns.DATA)
                            if (col >= 0) {
                                val directPath = c.getString(col)
                                if (!directPath.isNullOrBlank()) {
                                    val f = File(directPath)
                                    if (f.exists() && f.canRead()) return f.absolutePath
                                }
                            }
                        }
                    }
                } catch (_: Exception) {}

                // 2) Copy content stream into cacheDir/opened_external with proper display name & extension
                var displayName: String? = null
                try {
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (idx >= 0) displayName = c.getString(idx)
                        }
                    }
                } catch (_: Exception) {}

                val mime = contentResolver.getType(uri) ?: fallbackMime
                val extFromMime = if (!mime.isNullOrBlank()) {
                    MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
                } else null

                var safeName = (displayName ?: uri.lastPathSegment ?: "external_file")
                    .replace(Regex("[\\\\/:*?\"<>|]"), "_")
                    .trim()
                if (safeName.isEmpty()) safeName = "external_file"
                if (!safeName.contains('.') && !extFromMime.isNullOrBlank()) {
                    safeName = "$safeName.$extFromMime"
                }

                val outDir = File(cacheDir, "opened_external")
                if (!outDir.exists()) outDir.mkdirs()
                val outFile = File(outDir, safeName)
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(outFile).use { output ->
                        input.copyTo(output, 64 * 1024)
                    }
                } ?: return null
                if (outFile.exists() && outFile.length() > 0L) {
                    return outFile.absolutePath
                }
            }
        } catch (_: Exception) {}
        return null
    }
}
