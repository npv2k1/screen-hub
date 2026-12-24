package io.github.npv2k1.screenhub

import java.io.DataInputStream
import java.io.File
import java.io.IOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolTest {
    private val vectors = File(System.getProperty("vectors")!!).readLines()
        .filter { it.isNotBlank() && !it.startsWith("#") }
        .associate { line -> line.split(" ").let { (name, hex) -> name to bytes(hex) } }

    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    private fun read(data: ByteArray) = Protocol.read(DataInputStream(data.inputStream()))

    @Test
    fun encodesClientVectors() {
        assertArrayEquals(vectors["hello"], Protocol.hello(2340, 1080, 420, 120, "abc123", "Máy A"))
        assertArrayEquals(
            vectors["touch"],
            // Fingers can leave the view while dragging.
            Protocol.touch(listOf(Protocol.Touch(0, -0.1f, 1.5f), Protocol.Touch(3, 0.2f, 0.4f)), cancelled = false),
        )
        assertArrayEquals(vectors["touch_cancel"], Protocol.touch(emptyList(), cancelled = true))
        assertArrayEquals(vectors["ack"], Protocol.ack(1234567890123))
    }

    @Test
    fun decodesHostVectors() {
        val config = read(vectors["config"]!!) as Protocol.HostMessage.Config
        assertEquals(2340 to 1080, config.width to config.height)
        assertArrayEquals(bytes("00000001676400280000000168ee3cb0"), config.parameterSets)

        val video = read(vectors["video"]!!) as Protocol.HostMessage.Video
        assertTrue(video.keyframe)
        assertEquals(1234567890123, video.ptsUs)
        assertArrayEquals(bytes("00000001658884"), ByteArray(video.data.remaining()).also(video.data::get))

        val error = read(vectors["error"]!!) as Protocol.HostMessage.Error
        assertEquals(2 to "wrong token", error.code to error.message)

        assertEquals(Protocol.HostMessage.KeepAwake, read(vectors["keep_awake"]!!))
    }

    @Test
    fun rejectsBadInput() {
        for (hex in listOf("00000000", "ffffffff", "0000000177", "000000028201")) {
            assertThrows(IOException::class.java) { read(bytes(hex)) }
        }
    }

    @Test
    fun cutsLongNames() {
        val hello = Protocol.hello(1, 1, 1, 1, "", "x".repeat(300))
        assertEquals(4 + 1 + 16 + 1 + 1 + 255, hello.size)
    }
}
