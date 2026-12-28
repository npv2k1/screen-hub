package io.github.npv2k1.screenhub

import android.annotation.SuppressLint
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/** Opens a TLS connection that accepts only the exact certificate SHA-256 fingerprint from QR pairing. */
object PinnedTls {
    fun connect(host: String, port: Int, fingerprintHex: String, connectTimeoutMs: Int = 2500): SSLSocket {
        val expected = Pairing.hexToBytes(fingerprintHex)?.takeIf { it.size == 32 }
            ?: throw IllegalArgumentException("Invalid certificate fingerprint")
        val context = SSLContext.getInstance("TLS").apply {
            init(null, arrayOf<TrustManager>(PinnedTrustManager(expected)), null)
        }
        val raw = Socket()
        try {
            raw.tcpNoDelay = true
            raw.connect(InetSocketAddress(host, port), connectTimeoutMs)
            val ssl = context.socketFactory.createSocket(raw, host, port, true) as SSLSocket
            ssl.soTimeout = 5000
            ssl.startHandshake()
            ssl.soTimeout = 0
            return ssl
        } catch (e: IOException) {
            try {
                raw.close()
            } catch (_: IOException) {
            }
            throw e
        }
    }
}

/** Verifies the peer leaf certificate strictly against the pinned SHA-256 digest. */
@SuppressLint("CustomX509TrustManager")
internal class PinnedTrustManager(private val expectedSha256: ByteArray) : X509TrustManager {
    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        throw CertificateException("Client authentication is not supported")
    }

    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        if (chain.isNullOrEmpty()) {
            throw CertificateException("Missing server certificate")
        }
        val actual = Pairing.sha256(chain[0].encoded)
        if (!MessageDigest.isEqual(actual, expectedSha256)) {
            throw CertificateException("Server certificate fingerprint mismatch")
        }
    }

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}
