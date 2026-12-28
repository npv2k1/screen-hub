package io.github.npv2k1.screenhub

import java.math.BigInteger
import java.security.Principal
import java.security.PublicKey
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.Date
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class PairingTest {
    private val fingerprint = "a1b2c3d4".repeat(8)
    private val token = "0f".repeat(32)

    @Test
    fun parsesValidUriWithUnicodeAndSpecialCharacters() {
        val raw = "screenhub://pair?v=1&h=192.168.1.20&p=38471&t=$token&f=${fingerprint.uppercase()}&n=MacBook%20c%E1%BB%A7a%20Nam%20%26%20Co%3F%20%3D%2B"
        val parsed = Pairing.parse(raw)
        assertNotNull(parsed)
        assertEquals("192.168.1.20", parsed?.host)
        assertEquals(38471, parsed?.port)
        assertEquals(token, parsed?.token)
        assertEquals(fingerprint, parsed?.fingerprint)
        assertEquals("a1b2c3d4a1b2c3d4", parsed?.fingerprintPrefix)
        assertEquals("MacBook của Nam & Co? =+", parsed?.name)
    }

    @Test
    fun defaultsMissingNameToMac() {
        val raw = "screenhub://pair?v=1&h=10.0.0.8&p=38471&t=$token&f=$fingerprint"
        val parsed = Pairing.parse(raw)
        assertEquals("Mac", parsed?.name)
    }

    @Test
    fun rejectsMalformedUris() {
        val valid = "screenhub://pair?v=1&h=192.168.1.2&p=38471&t=$token&f=$fingerprint"
        assertNotNull(Pairing.parse(valid))
        assertNull(Pairing.parse("http://pair?v=1&h=192.168.1.2&p=38471&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://other?v=1&h=192.168.1.2&p=38471&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=2&h=192.168.1.2&p=38471&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=&p=38471&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=0&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=70000&t=$token&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=&f=$fingerprint"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=$token&f=abcd"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=$token&f=${"z".repeat(64)}"))
        assertNull(Pairing.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=$token&f=$fingerprint&n=%ZZ"))
    }

    @Test
    fun pinnedTrustManagerAcceptsOnlyMatchingFingerprint() {
        val certBytes = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8)
        val wrongBytes = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 9)
        val expected = Pairing.sha256(certBytes)
        val manager = PinnedTrustManager(expected)

        manager.checkServerTrusted(arrayOf(FakeCertificate(certBytes)), "ECDHE_ECDSA")

        assertThrows(CertificateException::class.java) {
            manager.checkServerTrusted(arrayOf(FakeCertificate(wrongBytes)), "ECDHE_ECDSA")
        }
        assertThrows(CertificateException::class.java) {
            manager.checkServerTrusted(emptyArray(), "ECDHE_ECDSA")
        }
        assertThrows(CertificateException::class.java) {
            manager.checkServerTrusted(null, "ECDHE_ECDSA")
        }
        assertThrows(CertificateException::class.java) {
            manager.checkClientTrusted(arrayOf(FakeCertificate(certBytes)), "ECDHE_ECDSA")
        }
    }

    private class FakeCertificate(private val der: ByteArray) : X509Certificate() {
        override fun getEncoded(): ByteArray = der
        override fun verify(key: PublicKey?) = Unit
        override fun verify(key: PublicKey?, sigProvider: String?) = Unit
        override fun toString(): String = "FakeCertificate"
        override fun getPublicKey(): PublicKey = throw UnsupportedOperationException()
        override fun hasUnsupportedCriticalExtension(): Boolean = false
        override fun getCriticalExtensionOIDs(): Set<String> = emptySet()
        override fun getNonCriticalExtensionOIDs(): Set<String> = emptySet()
        override fun getExtensionValue(oid: String?): ByteArray? = null
        override fun checkValidity() = Unit
        override fun checkValidity(date: Date?) = Unit
        override fun getVersion(): Int = 3
        override fun getSerialNumber(): BigInteger = BigInteger.ONE
        @Deprecated("Deprecated in Java")
        override fun getIssuerDN(): Principal = throw UnsupportedOperationException()
        @Deprecated("Deprecated in Java")
        override fun getSubjectDN(): Principal = throw UnsupportedOperationException()
        override fun getNotBefore(): Date = Date(0)
        override fun getNotAfter(): Date = Date(Long.MAX_VALUE)
        override fun getTBSCertificate(): ByteArray = der
        override fun getSignature(): ByteArray = ByteArray(0)
        override fun getSigAlgName(): String = "SHA256withECDSA"
        override fun getSigAlgOID(): String = "1.2.840.10045.4.3.2"
        override fun getSigAlgParams(): ByteArray? = null
        override fun getIssuerUniqueID(): BooleanArray? = null
        override fun getSubjectUniqueID(): BooleanArray? = null
        override fun getKeyUsage(): BooleanArray? = null
        override fun getBasicConstraints(): Int = -1
    }
}
