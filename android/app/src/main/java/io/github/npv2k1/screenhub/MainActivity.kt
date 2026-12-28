package io.github.npv2k1.screenhub

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

class MainActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var video: SurfaceView
    private lateinit var overlay: LinearLayout
    private lateinit var status: TextView
    private lateinit var scanButton: Button
    private lateinit var forgetButton: Button

    private var client: StreamClient? = null
    private var discovery: HostDiscovery? = null
    private var replaced = false
    private var certMismatch = false

    @Volatile
    private var pairedHost: PairedHost? = null

    /** The surface passes through several sizes while the system bars hide. */
    private val connect = Runnable { startClient() }

    @SuppressLint("ClickableViewAccessibility")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        saveToken(intent)
        pairedHost = loadPairedHost()

        video = SurfaceView(this).apply {
            holder.addCallback(this@MainActivity)
            setOnTouchListener { view, event -> onVideoTouch(view, event) }
        }
        status = TextView(this).apply {
            gravity = Gravity.CENTER
            textSize = 18f
            setTextColor(Color.WHITE)
            setPadding(dp(24), 0, dp(24), dp(20))
        }
        scanButton = Button(this).apply {
            setOnClickListener { openQrScanner() }
        }
        forgetButton = Button(this).apply {
            setText(R.string.forget_mac)
            setOnClickListener { forgetPairedHost() }
        }
        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            addView(scanButton)
            addView(
                forgetButton,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { leftMargin = dp(12) },
            )
        }
        overlay = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            addView(status)
            addView(buttons)
        }
        setContentView(FrameLayout(this).apply {
            addView(video)
            addView(this@MainActivity.overlay)
        })

        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        hideSystemBars()
        updateOverlayButtons()
        status.text = waitingText()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (saveToken(intent) || replaced || certMismatch) reconnect()
    }

    @Deprecated("Using platform Activity without AndroidX")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_SCAN_QR || resultCode != RESULT_OK) return
        val uri = data?.getStringExtra(QrScannerActivity.EXTRA_URI) ?: return
        val parsed = Pairing.parse(uri) ?: return
        savePairedHost(parsed)
        pairedHost = parsed
        certMismatch = false
        updateOverlayButtons()
        startDiscovery()
        if (video.holder.surface.isValid) startClient()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = reconnect()

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        video.removeCallbacks(connect)
        stopDiscovery()
        stopClient()
    }

    override fun onDestroy() {
        stopDiscovery()
        stopClient()
        super.onDestroy()
    }

    private fun openQrScanner() {
        @Suppress("DEPRECATION")
        startActivityForResult(Intent(this, QrScannerActivity::class.java), REQ_SCAN_QR)
    }

    private fun forgetPairedHost() {
        clearPairedHost()
        pairedHost = null
        certMismatch = false
        stopDiscovery()
        updateOverlayButtons()
        if (video.holder.surface.isValid) {
            startClient()
        } else {
            status.text = waitingText()
        }
    }

    private fun reconnect() {
        video.removeCallbacks(connect)
        video.postDelayed(connect, 300)
    }

    private fun startClient() {
        stopClient()
        replaced = false
        certMismatch = false
        val holder = video.holder
        if (!holder.surface.isValid) return
        val width = holder.surfaceFrame.width()
        val height = holder.surfaceFrame.height()
        val densityDpi = resources.displayMetrics.densityDpi
        @Suppress("DEPRECATION")
        val refreshHz = windowManager.defaultDisplay.refreshRate.toInt()
        val deviceName = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
        val adbToken = preferences().getString(TOKEN, "")!!

        startDiscovery()
        var current: StreamClient? = null
        current = StreamClient(
            surface = holder.surface,
            helloForToken = { token ->
                Protocol.hello(
                    width = width,
                    height = height,
                    densityDpi = densityDpi,
                    refreshHz = refreshHz,
                    token = token,
                    deviceName = deviceName,
                )
            },
            adbToken = adbToken,
            pairedHostProvider = { pairedHost },
        ) { state ->
            runOnUiThread { if (client != null && client === current) show(state) }
        }
        client = current
        show(StreamClient.State.Waiting)
    }

    private fun stopClient() {
        client?.close()
        client = null
    }

    private fun startDiscovery() {
        val target = pairedHost
        if (target == null) {
            stopDiscovery()
            return
        }
        stopDiscovery()
        discovery = HostDiscovery(this, target.fingerprintPrefix) { host, port ->
            val current = pairedHost ?: return@HostDiscovery
            if (current.fingerprintPrefix != target.fingerprintPrefix) return@HostDiscovery
            if (current.host != host || current.port != port) {
                val updated = current.copy(host = host, port = port)
                pairedHost = updated
                updatePairedEndpoint(host, port)
                client?.wakeUp()
            }
        }.also { it.start() }
    }

    private fun stopDiscovery() {
        discovery?.close()
        discovery = null
    }

    private fun show(state: StreamClient.State) {
        replaced = state == StreamClient.State.Replaced
        certMismatch = state == StreamClient.State.CertMismatch
        if (state == StreamClient.State.Streaming) {
            overlay.visibility = View.GONE
            stopDiscovery()
        } else {
            overlay.visibility = View.VISIBLE
            updateOverlayButtons()
            if (state == StreamClient.State.Waiting && pairedHost != null && discovery == null && video.holder.surface.isValid) {
                startDiscovery()
            }
        }
        status.text = when (state) {
            StreamClient.State.Waiting -> waitingText()
            StreamClient.State.Connected, StreamClient.State.Streaming -> getString(R.string.connecting)
            StreamClient.State.Replaced -> getString(R.string.replaced)
            StreamClient.State.CertMismatch -> getString(R.string.cert_mismatch)
            is StreamClient.State.Refused -> state.message
        }
    }

    private fun waitingText(): String {
        val host = pairedHost ?: return getString(R.string.waiting)
        return getString(R.string.waiting_wifi, host.name)
    }

    private fun updateOverlayButtons() {
        val isPaired = pairedHost != null
        scanButton.setText(if (isPaired) R.string.pair_another_mac else R.string.scan_qr)
        forgetButton.visibility = if (isPaired) View.VISIBLE else View.GONE
    }

    private fun onVideoTouch(view: View, event: MotionEvent): Boolean {
        if (replaced) {
            if (event.actionMasked == MotionEvent.ACTION_UP) startClient()
            return true
        }
        // Deliver moves at once, not once per frame.
        if (event.actionMasked == MotionEvent.ACTION_DOWN) view.requestUnbufferedDispatch(event)
        val cancelled = event.actionMasked == MotionEvent.ACTION_CANCEL
        val lifted = when (event.actionMasked) {
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> event.actionIndex
            else -> -1
        }
        val touches = if (cancelled) emptyList() else (0 until event.pointerCount).filter { it != lifted }.map {
            Protocol.Touch(event.getPointerId(it), event.getX(it) / view.width, event.getY(it) / view.height)
        }
        client?.sendTouch(touches, cancelled)
        return true
    }

    /** The Mac opens the app with its token. Returns whether it changed. */
    private fun saveToken(intent: Intent): Boolean {
        val token = intent.getStringExtra(TOKEN) ?: return false
        if (token == preferences().getString(TOKEN, null)) return false
        preferences().edit().putString(TOKEN, token).apply()
        return true
    }

    private fun loadPairedHost(): PairedHost? {
        val prefs = preferences()
        val host = prefs.getString(PAIR_HOST, null) ?: return null
        val port = prefs.getInt(PAIR_PORT, 0)
        val token = prefs.getString(PAIR_TOKEN, null) ?: return null
        val fingerprint = prefs.getString(PAIR_FP, null) ?: return null
        val name = prefs.getString(PAIR_NAME, null) ?: "Mac"
        if (host.isEmpty() || port !in 1..65535 || token.isEmpty() || !Pairing.isValidFingerprint(fingerprint)) return null
        return PairedHost(host, port, token, fingerprint, name)
    }

    private fun savePairedHost(paired: PairedHost) {
        preferences().edit()
            .putString(PAIR_HOST, paired.host)
            .putInt(PAIR_PORT, paired.port)
            .putString(PAIR_TOKEN, paired.token)
            .putString(PAIR_FP, paired.fingerprint)
            .putString(PAIR_NAME, paired.name)
            .apply()
    }

    private fun updatePairedEndpoint(host: String, port: Int) {
        preferences().edit()
            .putString(PAIR_HOST, host)
            .putInt(PAIR_PORT, port)
            .apply()
    }

    private fun clearPairedHost() {
        preferences().edit()
            .remove(PAIR_HOST)
            .remove(PAIR_PORT)
            .remove(PAIR_TOKEN)
            .remove(PAIR_FP)
            .remove(PAIR_NAME)
            .apply()
    }

    private fun preferences() = getSharedPreferences("screenhub", Context.MODE_PRIVATE)

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            @Suppress("DEPRECATION")
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.apply {
                hide(WindowInsets.Type.systemBars())
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
    }

    private companion object {
        const val REQ_SCAN_QR = 200
        const val TOKEN = "token"
        const val PAIR_HOST = "pair_host"
        const val PAIR_PORT = "pair_port"
        const val PAIR_TOKEN = "pair_token"
        const val PAIR_FP = "pair_fingerprint"
        const val PAIR_NAME = "pair_name"
    }
}
