package io.github.npv2k1.screenhub

import android.view.Surface
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.concurrent.thread

/** Connects to the Mac through adb, shows its picture on [surface] and reconnects until closed. */
class StreamClient(
    private val surface: Surface,
    private val hello: ByteArray,
    private val onState: (State) -> Unit,
) : AutoCloseable {
    sealed interface State {
        data object Waiting : State
        data object Connected : State
        data object Streaming : State
        /** Another phone took over. The client has stopped, so that the two do not keep replacing each other. */
        data object Replaced : State
        data class Refused(val message: String) : State
    }

    @Volatile
    private var closed = false

    @Volatile
    private var socket: Socket? = null

    /** Set once HELLO is sent, because it must be the first message. */
    @Volatile
    private var touchTarget: Socket? = null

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

    /** Returns once nothing uses the surface any more. */
    override fun close() {
        closed = true
        touchWriter.shutdown()
        closeSocket()
        worker.interrupt()
        worker.join()
    }

    private fun run() {
        while (!closed) {
            val end = try {
                session()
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
            if (end == State.Replaced) return
            try {
                Thread.sleep(1000)
            } catch (_: InterruptedException) {
                return
            }
        }
    }

    /** Runs until the connection ends, and returns why. */
    private fun session(): State {
        val socket = Socket()
        this.socket = socket
        if (closed) return State.Waiting
        socket.tcpNoDelay = true
        socket.connect(InetSocketAddress("127.0.0.1", Protocol.PORT), 2000)
        socket.getOutputStream().write(hello)
        touchTarget = socket

        val input = DataInputStream(socket.getInputStream().buffered(256 * 1024))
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
                                send(socket, Protocol.ack(ptsUs))
                            },
                            onFailure = { closeQuietly(socket) },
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
