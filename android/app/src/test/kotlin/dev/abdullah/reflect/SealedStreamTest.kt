package dev.abdullah.reflect

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class SealedStreamTest {
    private val key = ByteArray(32) { it.toByte() }

    private fun data(size: Int) = ByteArray(size) { (it % 251).toByte() }

    private fun seal(data: ByteArray) =
        ByteArrayOutputStream().also { SealedStream.seal(ByteArrayInputStream(data), it, key) }.toByteArray()

    private fun unseal(sealed: ByteArray) =
        ByteArrayOutputStream().also { SealedStream.unseal(ByteArrayInputStream(sealed), it, key) }.toByteArray()

    @Test
    fun `sizes around the chunk size survive a round trip`() {
        for (size in listOf(0, 1, 65535, 65536, 65537, 3 * 65536)) {
            assertArrayEquals("$size", data(size), unseal(seal(data(size))))
        }
    }

    // sealed_stream_test.dart expects the same digest, so both write the same bytes.
    @Test
    fun `writes the format the Dart side reads`() {
        val digest = MessageDigest.getInstance("SHA-256").digest(seal(data(150000)))
        assertEquals(
            "699fbe12805de86e7ba20ad4d138dc9cf1c684446bc4c317b120e2cff17baf66",
            digest.joinToString("") { "%02x".format(it) },
        )
    }

    @Test
    fun `refuses what was changed, reordered or cut short`() {
        val sealed = seal(data(3 * 65536 + 10))
        val chunk = 65536 + 16
        val damaged = listOf(
            sealed.copyOf().also { it[chunk + 5] = (it[chunk + 5] + 1).toByte() },
            sealed.copyOfRange(chunk, 2 * chunk) + sealed.copyOfRange(0, chunk) +
                sealed.copyOfRange(2 * chunk, sealed.size),
            sealed.copyOfRange(0, chunk) + sealed.copyOfRange(2 * chunk, sealed.size),
            sealed.copyOf(2 * chunk),
            sealed.copyOf(2 * chunk + 100),
            sealed + 0,
            ByteArray(0),
        )
        for (bytes in damaged) assertThrows(DamagedStreamException::class.java) { unseal(bytes) }
    }
}
