package io.github.npv2k1.screenhub

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView

class MainActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var video: SurfaceView
    private lateinit var status: TextView
    private var client: StreamClient? = null
    private var replaced = false

    /** The surface passes through several sizes while the system bars hide. */
    private val connect = Runnable { startClient() }

    @SuppressLint("ClickableViewAccessibility")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        saveToken(intent)

        video = SurfaceView(this).apply {
            holder.addCallback(this@MainActivity)
            setOnTouchListener { view, event -> onVideoTouch(view, event) }
        }
        status = TextView(this).apply {
            gravity = Gravity.CENTER
            textSize = 18f
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.BLACK)
            setText(R.string.waiting)
        }
        setContentView(FrameLayout(this).apply {
            addView(video)
            addView(status)
        })

        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        hideSystemBars()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (saveToken(intent) || replaced) reconnect()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = reconnect()

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        video.removeCallbacks(connect)
        stopClient()
    }

    private fun reconnect() {
        video.removeCallbacks(connect)
        video.postDelayed(connect, 300)
    }

    private fun startClient() {
        stopClient()
        replaced = false
        val holder = video.holder
        if (!holder.surface.isValid) return
        @Suppress("DEPRECATION")
        val refreshHz = windowManager.defaultDisplay.refreshRate.toInt()
        val hello = Protocol.hello(
            width = holder.surfaceFrame.width(),
            height = holder.surfaceFrame.height(),
            densityDpi = resources.displayMetrics.densityDpi,
            refreshHz = refreshHz,
            token = preferences().getString(TOKEN, "")!!,
            deviceName = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL,
        )
        var current: StreamClient? = null
        current = StreamClient(holder.surface, hello) { state ->
            runOnUiThread { if (client != null && client === current) show(state) }
        }
        client = current
        show(StreamClient.State.Waiting)
    }

    private fun stopClient() {
        client?.close()
        client = null
    }

    private fun show(state: StreamClient.State) {
        replaced = state == StreamClient.State.Replaced
        status.visibility = if (state == StreamClient.State.Streaming) View.GONE else View.VISIBLE
        status.text = when (state) {
            StreamClient.State.Waiting -> getString(R.string.waiting)
            StreamClient.State.Connected, StreamClient.State.Streaming -> getString(R.string.connecting)
            StreamClient.State.Replaced -> getString(R.string.replaced)
            is StreamClient.State.Refused -> state.message
        }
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

    private fun preferences() = getSharedPreferences("screenhub", Context.MODE_PRIVATE)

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
        const val TOKEN = "token"
    }
}
