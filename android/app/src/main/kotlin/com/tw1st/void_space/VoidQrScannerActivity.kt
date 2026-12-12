@file:Suppress("DEPRECATION")

package com.tw1st.void_space

import android.app.Activity
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.hardware.Camera
import android.os.Bundle
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.util.EnumMap
import java.util.concurrent.atomic.AtomicBoolean

class VoidQrScannerActivity : Activity(), SurfaceHolder.Callback, Camera.PreviewCallback {
    private var camera: Camera? = null
    private lateinit var surfaceView: SurfaceView
    private val reader = MultiFormatReader()
    private val decoded = AtomicBoolean(false)
    private var lastDecodeTime = 0L

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val hints = EnumMap<DecodeHintType, Any>(DecodeHintType::class.java)
        hints[DecodeHintType.POSSIBLE_FORMATS] = listOf(BarcodeFormat.QR_CODE)
        hints[DecodeHintType.TRY_HARDER] = true
        reader.setHints(hints)

        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)

        surfaceView = SurfaceView(this)
        surfaceView.holder.addCallback(this)
        root.addView(
            surfaceView,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        )

        val overlay = ViewfinderOverlay(this)
        root.addView(
            overlay,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        )

        val title = TextView(this).apply {
            text = "SCAN RECEIVER QR CODE"
            setTextColor(Color.WHITE)
            textSize = 15f
            setPadding(32, 64, 32, 16)
            gravity = Gravity.CENTER
            letterSpacing = 0.12f
        }
        val titleLp = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            topMargin = 48
        }
        root.addView(title, titleLp)

        val closeBtn = TextView(this).apply {
            text = "CANCEL"
            setTextColor(Color.WHITE)
            textSize = 14f
            setBackgroundColor(0xFFE51930.toInt())
            setPadding(56, 26, 56, 26)
            gravity = Gravity.CENTER
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }
        val btnLp = FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            bottomMargin = 96
        }
        root.addView(closeBtn, btnLp)

        setContentView(root)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        try {
            camera = Camera.open()
            val cam = camera ?: return
            cam.setDisplayOrientation(90)
            val params = cam.parameters
            if (params.supportedFocusModes?.contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE) == true) {
                params.focusMode = Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE
            } else if (params.supportedFocusModes?.contains(Camera.Parameters.FOCUS_MODE_AUTO) == true) {
                params.focusMode = Camera.Parameters.FOCUS_MODE_AUTO
            }
            val bestSize = params.supportedPreviewSizes
                ?.filter { it.width in 640..1280 }
                ?.minByOrNull { kotlin.math.abs(it.width - 960) }
            if (bestSize != null) {
                params.setPreviewSize(bestSize.width, bestSize.height)
            }
            cam.parameters = params
            cam.setPreviewDisplay(holder)
            cam.setPreviewCallback(this)
            cam.startPreview()
        } catch (_: Exception) {
            setResult(RESULT_CANCELED)
            finish()
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        releaseCamera()
    }

    override fun onPause() {
        super.onPause()
        releaseCamera()
    }

    private fun releaseCamera() {
        try {
            camera?.setPreviewCallback(null)
            camera?.stopPreview()
            camera?.release()
        } catch (_: Exception) {}
        camera = null
    }

    override fun onPreviewFrame(data: ByteArray?, cam: Camera?) {
        if (data == null || cam == null || decoded.get()) return
        val now = System.currentTimeMillis()
        if (now - lastDecodeTime < 140) return
        lastDecodeTime = now

        try {
            val size = cam.parameters.previewSize
            val w = size.width
            val h = size.height
            val crop = (minOf(w, h) * 0.72).toInt()
            val left = (w - crop) / 2
            val top = (h - crop) / 2
            val source = PlanarYUVLuminanceSource(data, w, h, left, top, crop, crop, false)
            val bitmap = BinaryBitmap(HybridBinarizer(source))
            val res = reader.decodeWithState(bitmap)
            if (res != null && res.text.isNotEmpty() && decoded.compareAndSet(false, true)) {
                val out = Intent().putExtra("qr_text", res.text)
                setResult(RESULT_OK, out)
                finish()
            }
        } catch (_: Exception) {
            // NotFoundException is expected on frames without a QR
        } finally {
            reader.reset()
        }
    }

    private class ViewfinderOverlay(activity: Activity) : View(activity) {
        private val dimPaint = Paint().apply { color = 0x88000000.toInt() }
        private val borderPaint = Paint().apply {
            color = 0xFFE51930.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 7f
            isAntiAlias = true
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val box = (minOf(width, height) * 0.66f)
            val left = (width - box) / 2f
            val top = (height - box) / 2f
            val right = left + box
            val bottom = top + box

            canvas.drawRect(0f, 0f, width.toFloat(), top, dimPaint)
            canvas.drawRect(0f, bottom, width.toFloat(), height.toFloat(), dimPaint)
            canvas.drawRect(0f, top, left, bottom, dimPaint)
            canvas.drawRect(right, top, width.toFloat(), bottom, dimPaint)
            canvas.drawRect(left, top, right, bottom, borderPaint)
        }
    }
}
