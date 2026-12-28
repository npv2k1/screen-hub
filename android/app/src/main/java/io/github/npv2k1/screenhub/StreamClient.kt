package io.github.npv2k1.screenhub

import android.view.Surface
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.cert.CertificateException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import javax.net.ssl.SSLHandshakeException
import kotlin.concurrent.thread

/**
 * Connects to the Mac (preferring USB/adb loopback when available, otherwise direct Wi-Fi with
 * certificate-pinned TLS), shows its picture on [surface], and reconnects until closed.
 */
class StreamClient(
    private val surface: Surface,
    private val helloForToken: (String) -> ByteArray,
    private val adbToken: String,
    private val pairedHostProvider: () -> PairedHost?,
    private val onState: (State) -> Unit,
) : AutoCloseable {
    sealed interface State {
        data object Waiting : State
        data object Connected : State
        data object Streaming : State
        /** Another phone took over. The client has stopped, so that the two do not keep replacing each other. */
        data object Replaced : State
        /** The Mac's TLS certificate no longer matches the pinned fingerprint from QR pairing. */
        data object CertMismatch : State
        data class Refused(val message: String) : State
    }

    @Volatile
    private var closed = false

    @Volatile
    private var socket: Socket? = null

    /** Set once HELLO is sent, because it must be the first message. */
    @Volatile
    private var touchTarget: Socket? = null

    private val wakeLock = Object()
    private var wakeRequested = false

    // Touches come from the main thread, which may not write to a socket.
    private val touchWriter = Executors.newSingleThreadExecutor()
    private val worker = thread(name = "stream-client", priority = Thread.MAX_PRIORITY) { run() }

    fun sendTouch(touches: List<Protocol.Touch>, cancelled: Boolean) {
        val target = touchTarget ?: return
        try {
            touchWriter.execute { send(target, Protocol.touch(touches, cancelled)) }
        } catch (_: RejectedExecutionException) {
            // Closed meanwhile.
        }
    }

    /** Wakes the reconnect loop immediately, for example after Bonjour resolves a new Mac IP. */
    fun wakeUp() {
        synchronized(wakeLock) {
            wakeRequested = true
            wakeLock.notifyAll()
        }
    }

    /** Returns once nothing uses the surface any more. */
    override fun close() {
        closed = true
        touchWriter.shutdown()
        closeSocket()
        wakeUp()
        worker.interrupt()
        worker.join()
    }

    private fun run() {
        while (!closed) {
            val end = try {
                session()
            } catch (e: SSLHandshakeException) {
                if (e.cause is CertificateException) State.CertMismatch else State.Waiting
            } catch (_: CertificateException) {
                State.CertMismatch
            } catch (_: IOException) {
                State.Waiting
            } catch (_: IllegalStateException) {
                // MediaCodec, for example when another app took the decoder.
                State.Waiting
            } finally {
                closeSocket()
            }
            if (closed) return
            onState(end)
            if (end == State.Replaced || end == State.CertMismatch) return
            if (!sleepBeforeRetry()) return
        }
    }

    private fun sleepBeforeRetry(): Boolean {
        synchronized(wakeLock) {
            if (closed) return false
            if (wakeRequested) {
                wakeRequested = false
                return true
            }
            try {
                wakeLock.wait(1000)
            } catch (_: InterruptedException) {
                return false
            }
            wakeRequested = false
            return !closed
        }
    }

    /** Runs until the connection ends, and returns why. */
    private fun session(): State {
        val (connected, hello) = connect() ?: return State.Waiting
        this.socket = connected
        if (closed) {
            closeQuietly(connected)
            return State.Waiting
        }
        connected.getOutputStream().write(hello)
        touchTarget = connected

        val input = DataInputStream(connected.getInputStream().buffered(256 * 1024))
        var decoder: VideoDecoder? = null
        try {
            while (true) {
                when (val message = Protocol.read(input)) {
                    is Protocol.HostMessage.Config -> {
                        onState(State.Connected)
                        decoder?.close()
                        decoder = null
                        var first = true
                        decoder = VideoDecoder(
                            surface,
                            message,
                            onRendered = { ptsUs ->
                                if (first) onState(State.Streaming)
                                first = false
                                send(connected, Protocol.ack(ptsUs))
                            },
                            onFailure = { closeQuietly(connected) },
                        )
                    }
                    is Protocol.HostMessage.Video -> decoder?.decode(message)
                    Protocol.HostMessage.KeepAwake -> Unit
                    is Protocol.HostMessage.Error ->
                        return if (message.code == Protocol.ERROR_REPLACED) State.Replaced else State.Refused(message.message)
                }
            }
        } finally {
            decoder?.close()
        }
    }

    private fun connect(): Pair<Socket, ByteArray>? {
        val loopback = Socket()
        try {
            loopback.tcpNoDelay = true
            loopback.connect(InetSocketAddress("127.0.0.1", Protocol.PORT), 300)
            return loopback to helloForToken(adbToken)
        } catch (_: IOException) {
            closeQuietly(loopback)
        }
        if (closed) return null
        val paired = pairedHostProvider() ?: return null
        val tlsSocket = PinnedTls.connect(paired.host, paired.port, paired.fingerprint, connectTimeoutMs = 2500)
        return tlsSocket to helloForToken(paired.token)
    }

    private fun send(target: Socket, bytes: ByteArray) {
        try {
            synchronized(target) { target.getOutputStream().write(bytes) }
        } catch (_: IOException) {
            // The reader notices too, and reconnects.
        }
    }

    private fun closeSocket() {
        touchTarget = null
        socket?.let(::closeQuietly)
        socket = null
    }

    private fun closeQuietly(socket: Socket) {
        try {
            socket.close()
        } catch (_: IOException) {
        }
    }
}
