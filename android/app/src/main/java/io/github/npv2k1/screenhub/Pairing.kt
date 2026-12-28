package io.github.npv2k1.screenhub

import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URISyntaxException
import java.security.MessageDigest

/** Saved Wi-Fi pairing information scanned from the Mac's QR code. */
data class PairedHost(
    val host: String,
    val port: Int,
    val token: String,
    val fingerprint: String,
    val name: String,
) {
    /** Prefix matched against the Bonjour TXT `fp` record. */
    val fingerprintPrefix: String
        get() = fingerprint.take(16)
}

/** Pure JVM parser and crypto helpers so unit tests run without Android stubs. */
object Pairing {
    const val BONJOUR_TYPE = "_screenhub._tcp."
    const val DEFAULT_TLS_PORT = 38471
    private const val SCHEME = "screenhub"
    private const val URI_VERSION = "1"

    fun parse(raw: String): PairedHost? {
        val uri = try {
            URI(raw)
        } catch (_: URISyntaxException) {
            return null
        }
        if (!uri.scheme.equals(SCHEME, ignoreCase = true)) return null
        if (!uri.host.equals("pair", ignoreCase = true)) return null
        val query = uri.rawQuery ?: return null

        val params = HashMap<String, String>()
        for (pair in query.split('&')) {
            val eq = pair.indexOf('=')
            if (eq <= 0) continue
            val key = percentDecode(pair.substring(0, eq)) ?: return null
            val value = percentDecode(pair.substring(eq + 1)) ?: return null
            params[key] = value
        }

        if (params["v"] != URI_VERSION) return null
        val host = params["h"]?.takeIf { it.isNotEmpty() } ?: return null
        val port = params["p"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        val token = params["t"]?.takeIf { it.isNotEmpty() } ?: return null
        val fingerprint = params["f"]?.lowercase()?.takeIf { isValidFingerprint(it) } ?: return null
        val name = params["n"]?.takeIf { it.isNotEmpty() } ?: "Mac"
        return PairedHost(host, port, token, fingerprint, name)
    }

    fun isValidFingerprint(value: String): Boolean {
        if (value.length != 64) return false
        return value.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }
    }

    fun hexToBytes(hex: String): ByteArray? {
        if (hex.length % 2 != 0) return null
        val out = ByteArray(hex.length / 2)
        for (i in out.indices) {
            val hi = hexDigit(hex[i * 2])
            val lo = hexDigit(hex[i * 2 + 1])
            if (hi < 0 || lo < 0) return null
            out[i] = ((hi shl 4) or lo).toByte()
        }
        return out
    }

    fun bytesToHex(bytes: ByteArray): String {
        val hexChars = "0123456789abcdef"
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = hexChars[v ushr 4]
            out[i * 2 + 1] = hexChars[v and 0x0F]
        }
        return String(out)
    }

    fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    private fun hexDigit(c: Char): Int = when (c) {
        in '0'..'9' -> c - '0'
        in 'a'..'f' -> c - 'a' + 10
        in 'A'..'F' -> c - 'A' + 10
        else -> -1
    }

    private fun percentDecode(input: String): String? {
        val out = ByteArrayOutputStream(input.length)
        var i = 0
        while (i < input.length) {
            val c = input[i]
            if (c == '%') {
                if (i + 2 >= input.length) return null
                val hi = hexDigit(input[i + 1])
                val lo = hexDigit(input[i + 2])
                if (hi < 0 || lo < 0) return null
                out.write((hi shl 4) or lo)
                i += 3
            } else {
                out.write(c.code)
                i++
            }
        }
        return out.toString(Charsets.UTF_8.name())
    }
}
