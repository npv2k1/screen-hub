package io.github.npv2k1.screenhub

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.Image
import android.media.ImageReader
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Size
import android.util.TypedValue
import android.view.Gravity
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors
import kotlin.math.abs

/** Full-screen Camera2 QR scanner returning the scanned `screenhub://pair` URI. */
class QrScannerActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var preview: SurfaceView
    private lateinit var hintText: TextView
    private lateinit var retryButton: Button
    private lateinit var frameBox: View

    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private val sessionExecutor = Executors.newSingleThreadExecutor()

    private var surfaceReady = false
    private var openingCamera = false
    private var matched = false
    private var lastDecodeMs = 0L
    private var yBuffer = ByteArray(0)
    private val qrReader = QRCodeReader()
    private val decodeHints = mapOf(DecodeHintType.TRY_HARDER to true)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        preview = SurfaceView(this).apply {
            holder.addCallback(this@QrScannerActivity)
        }

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(preview, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        }

        val boxSize = dp(240)
        frameBox = View(this).apply {
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(3), Color.WHITE)
                cornerRadius = dp(16).toFloat()
            }
        }
        root.addView(
            frameBox,
            FrameLayout.LayoutParams(boxSize, boxSize, Gravity.CENTER),
        )

        hintText = TextView(this).apply {
            gravity = Gravity.CENTER
            textSize = 15f
            setTextColor(Color.WHITE)
            setText(R.string.scan_qr_hint)
            setPadding(dp(24), dp(12), dp(24), dp(12))
            setBackgroundColor(Color.argb(150, 0, 0, 0))
        }
        root.addView(
            hintText,
            FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP).apply {
                topMargin = dp(24)
            },
        )

        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(16), dp(16), dp(28))
        }
        retryButton = Button(this).apply {
            setText(R.string.camera_retry)
            visibility = View.GONE
            setOnClickListener { requestCameraPermission() }
        }
        val cancelButton = Button(this).apply {
            setText(R.string.cancel)
            setOnClickListener { finish() }
        }
        controls.addView(retryButton)
        controls.addView(cancelButton)
        root.addView(
            controls,
            FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM),
        )

        setContentView(root)
    }

    override fun onResume() {
        super.onResume()
        startCameraThread()
        if (hasCameraPermission()) {
            retryButton.visibility = View.GONE
            frameBox.visibility = View.VISIBLE
            hintText.setText(R.string.scan_qr_hint)
            if (surfaceReady) openCamera()
        } else {
            requestCameraPermission()
        }
    }

    override fun onPause() {
        closeCamera()
        stopCameraThread()
        super.onPause()
    }

    override fun onDestroy() {
        sessionExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_CAMERA) return
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            retryButton.visibility = View.GONE
            frameBox.visibility = View.VISIBLE
            hintText.setText(R.string.scan_qr_hint)
            if (surfaceReady) openCamera()
        } else {
            frameBox.visibility = View.GONE
            hintText.setText(R.string.camera_permission_needed)
            retryButton.visibility = View.VISIBLE
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        surfaceReady = true
        if (hasCameraPermission()) openCamera()
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        surfaceReady = false
        closeCamera()
    }

    private fun hasCameraPermission(): Boolean =
        checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    private fun requestCameraPermission() {
        requestPermissions(arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
    }

    private fun startCameraThread() {
        if (cameraThread != null) return
        val thread = HandlerThread("qr-camera").also { it.start() }
        cameraThread = thread
        cameraHandler = Handler(thread.looper)
    }

    private fun stopCameraThread() {
        cameraThread?.quitSafely()
        try {
            cameraThread?.join()
        } catch (_: InterruptedException) {
        }
        cameraThread = null
        cameraHandler = null
    }

    @SuppressLint("MissingPermission")
    private fun openCamera() {
        if (openingCamera || cameraDevice != null || !surfaceReady || matched) return
        val handler = cameraHandler ?: return
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraId = chooseCameraId(manager)
        if (cameraId == null) {
            hintText.setText(R.string.camera_unavailable)
            frameBox.visibility = View.GONE
            return
        }

        val characteristics = try {
            manager.getCameraCharacteristics(cameraId)
        } catch (_: CameraAccessException) {
            hintText.setText(R.string.camera_unavailable)
            return
        }
        val map = characteristics.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val analysisSize = chooseSize(map?.getOutputSizes(ImageFormat.YUV_420_888))
        val previewSize = chooseSize(map?.getOutputSizes(SurfaceHolder::class.java))
        preview.holder.setFixedSize(previewSize.width, previewSize.height)

        imageReader?.close()
        imageReader = ImageReader.newInstance(analysisSize.width, analysisSize.height, ImageFormat.YUV_420_888, 2).apply {
            setOnImageAvailableListener(::onImageAvailable, handler)
        }

        openingCamera = true
        try {
            manager.openCamera(
                cameraId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        openingCamera = false
                        if (matched || !surfaceReady) {
                            camera.close()
                            return
                        }
                        cameraDevice = camera
                        createSession(camera, characteristics)
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        openingCamera = false
                        camera.close()
                        if (cameraDevice === camera) cameraDevice = null
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        openingCamera = false
                        camera.close()
                        if (cameraDevice === camera) cameraDevice = null
                        runOnUiThread { hintText.setText(R.string.camera_unavailable) }
                    }
                },
                handler,
            )
        } catch (_: CameraAccessException) {
            openingCamera = false
            hintText.setText(R.string.camera_unavailable)
        }
    }

    private fun createSession(camera: CameraDevice, characteristics: CameraCharacteristics) {
        val readerSurface = imageReader?.surface ?: return
        val previewSurface = preview.holder.surface
        if (!previewSurface.isValid) return

        val targets = listOf(previewSurface, readerSurface)
        val callback = object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (cameraDevice !== camera || matched) {
                    session.close()
                    return
                }
                captureSession = session
                startRepeating(camera, session, targets, characteristics)
            }

            override fun onConfigureFailed(session: CameraCaptureSession) {
                runOnUiThread { hintText.setText(R.string.camera_unavailable) }
            }
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val outputs = targets.map { OutputConfiguration(it) }
                val config = SessionConfiguration(SessionConfiguration.SESSION_REGULAR, outputs, sessionExecutor, callback)
                camera.createCaptureSession(config)
            } else {
                @Suppress("DEPRECATION")
                camera.createCaptureSession(targets, callback, cameraHandler)
            }
        } catch (_: CameraAccessException) {
            runOnUiThread { hintText.setText(R.string.camera_unavailable) }
        }
    }

    private fun startRepeating(
        camera: CameraDevice,
        session: CameraCaptureSession,
        targets: List<Surface>,
        characteristics: CameraCharacteristics,
    ) {
        try {
            val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                targets.forEach(::addTarget)
                val afModes = characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES) ?: IntArray(0)
                if (afModes.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)) {
                    set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                }
            }.build()
            session.setRepeatingRequest(request, null, cameraHandler)
        } catch (_: CameraAccessException) {
            runOnUiThread { hintText.setText(R.string.camera_unavailable) }
        }
    }

    private fun onImageAvailable(reader: ImageReader) {
        val image = try {
            reader.acquireLatestImage()
        } catch (_: IllegalStateException) {
            null
        } ?: return

        try {
            if (matched) return
            val now = SystemClock.elapsedRealtime()
            if (now - lastDecodeMs < DECODE_INTERVAL_MS) return
            lastDecodeMs = now
            decodeQr(image)
        } finally {
            image.close()
        }
    }

    private fun decodeQr(image: Image) {
        val plane = image.planes[0]
        val width = image.width
        val height = image.height
        val rowStride = plane.rowStride
        val pixelStride = plane.pixelStride
        val needed = width * height
        if (yBuffer.size < needed) {
            yBuffer = ByteArray(needed)
        }
        val buffer = plane.buffer
        buffer.rewind()
        if (pixelStride == 1 && rowStride == width) {
            buffer.get(yBuffer, 0, needed)
        } else {
            for (row in 0 until height) {
                val rowStart = row * rowStride
                if (pixelStride == 1) {
                    buffer.position(rowStart)
                    buffer.get(yBuffer, row * width, width)
                } else {
                    for (col in 0 until width) {
                        yBuffer[row * width + col] = buffer.get(rowStart + col * pixelStride)
                    }
                }
            }
        }

        val source = PlanarYUVLuminanceSource(yBuffer, width, height, 0, 0, width, height, false)
        val bitmap = BinaryBitmap(HybridBinarizer(source))
        val text = try {
            qrReader.decode(bitmap, decodeHints).text
        } catch (_: NotFoundException) {
            null
        } catch (_: Exception) {
            null
        } finally {
            qrReader.reset()
        } ?: return

        if (Pairing.parse(text) != null) {
            matched = true
            runOnUiThread {
                setResult(RESULT_OK, Intent().putExtra(EXTRA_URI, text))
                finish()
            }
        } else {
            runOnUiThread {
                if (!matched) hintText.setText(R.string.scan_qr_invalid)
            }
        }
    }

    private fun closeCamera() {
        openingCamera = false
        captureSession?.close()
        captureSession = null
        cameraDevice?.close()
        cameraDevice = null
        imageReader?.close()
        imageReader = null
    }

    private fun chooseCameraId(manager: CameraManager): String? {
        return try {
            val ids = manager.cameraIdList
            ids.firstOrNull { id ->
                manager.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
            } ?: ids.firstOrNull()
        } catch (_: CameraAccessException) {
            null
        }
    }

    private fun chooseSize(sizes: Array<Size>?): Size {
        if (sizes.isNullOrEmpty()) return Size(640, 480)
        val candidates = sizes.filter { it.width <= 1280 && it.height <= 960 }
        val pool = candidates.ifEmpty { sizes.toList() }
        return pool.minByOrNull { abs(it.width * it.height - 960 * 720) } ?: Size(640, 480)
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    companion object {
        const val EXTRA_URI = "uri"
        private const val REQ_CAMERA = 100
        private const val DECODE_INTERVAL_MS = 100L
    }
}
