package io.github.npv2k1.screenhub

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.nio.ByteBuffer

/** Wire format. See protocol/PROTOCOL.md; protocol/vectors.txt pins it for both apps. */
object Protocol {
    const val VERSION = 2
    const val PORT = 38470
    const val ERROR_REPLACED = 5
    private const val MAX_PAYLOAD = 16 * 1024 * 1024

    /** A finger, with its position as a fraction (0..1) of the screen. */
    data class Touch(val id: Int, val x: Float, val y: Float)

    sealed interface HostMessage {
        class Config(val width: Int, val height: Int, val parameterSets: ByteArray) : HostMessage
        /** [data] starts at its position. */
        class Video(val keyframe: Boolean, val ptsUs: Long, val data: ByteBuffer) : HostMessage
        class Error(val code: Int, val message: String) : HostMessage
        /** Only keeps Wi-Fi awake. */
        data object KeepAwake : HostMessage
    }

    fun hello(width: Int, height: Int, densityDpi: Int, refreshHz: Int, token: String, deviceName: String) = frame(0x01) {
        writeShort(VERSION)
        writeInt(width)
        writeInt(height)
        writeInt(densityDpi)
        writeShort(refreshHz)
        writeText(token)
        writeText(deviceName)
    }

    /** [touches] are all fingers now on the screen. */
    fun touch(touches: List<Touch>, cancelled: Boolean) = frame(0x02) {
        writeByte(if (cancelled) 1 else 0)
        writeByte(touches.size)
        for (t in touches) {
            writeByte(t.id)
            writeShort(fraction(t.x))
            writeShort(fraction(t.y))
        }
    }

    fun ack(ptsUs: Long) = frame(0x03) { writeLong(ptsUs) }

    /** Blocks until a whole message arrived. */
    fun read(input: DataInputStream): HostMessage {
        val length = input.readInt()
        if (length !in 1..MAX_PAYLOAD) throw IOException("Bad message length $length")
        val body = ByteBuffer.wrap(ByteArray(length).also(input::readFully))
        try {
            return when (val type = body.get().toInt() and 0xFF) {
                0x81 -> HostMessage.Config(body.getInt(), body.getInt(), ByteArray(body.remaining()).also(body::get))
                0x82 -> HostMessage.Video(body.get().toInt() and 1 != 0, body.getLong(), body)
                0x83 -> HostMessage.Error(body.get().toInt() and 0xFF, Charsets.UTF_8.decode(body).toString())
                0x84 -> HostMessage.KeepAwake
                else -> throw IOException("Unknown message type $type")
            }
        } catch (e: java.nio.BufferUnderflowException) {
            throw IOException("Truncated message", e)
        }
    }

    private fun frame(type: Int, body: DataOutputStream.() -> Unit): ByteArray {
        val payload = ByteArrayOutputStream()
        DataOutputStream(payload).apply { writeByte(type) }.body()
        return ByteBuffer.allocate(4 + payload.size()).putInt(payload.size()).put(payload.toByteArray()).array()
    }

    private fun fraction(value: Float) = Math.round(value.coerceIn(0f, 1f) * 65535)

    private fun DataOutputStream.writeText(text: String) {
        // Long names only lose their end.
        val bytes = text.toByteArray().let { if (it.size > 255) it.copyOf(255) else it }
        writeByte(bytes.size)
        write(bytes)
    }
}
