package dev.abdullah.reflect

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class DamagedStreamException : IOException("The encrypted data was changed or cut short")

/** Reads and writes the format that `sealed_stream.dart` describes, with the phone's own AES. */
object SealedStream {
    private const val CHUNK_BYTES = 64 * 1024
    private const val TAG_BYTES = 16

    /** Returns the size of the plaintext. */
    fun seal(from: InputStream, to: OutputStream, key: ByteArray): Long {
        var size = 0L
        chunks(from, CHUNK_BYTES, Cipher.ENCRYPT_MODE, key) { cipher, chunk ->
            to.write(cipher.doFinal(chunk))
            size += chunk.size
        }
        return size
    }

    /** Checks the whole of [from] and writes the plaintext, unless [to] is null. */
    @Throws(DamagedStreamException::class)
    fun unseal(from: InputStream, to: OutputStream?, key: ByteArray) =
        chunks(from, CHUNK_BYTES + TAG_BYTES, Cipher.DECRYPT_MODE, key) { cipher, chunk ->
            if (chunk.size < TAG_BYTES) throw DamagedStreamException()
            val plain = try {
                cipher.doFinal(chunk)
            } catch (e: AEADBadTagException) {
                throw DamagedStreamException()
            }
            to?.write(plain)
        }

    /** Reads one chunk ahead, because the last one is marked as such. */
    private fun chunks(from: InputStream, size: Int, mode: Int, key: ByteArray, use: (Cipher, ByteArray) -> Unit) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val secretKey = SecretKeySpec(key, "AES")
        var chunk = from.readUpTo(size)
        var index = 0L
        while (true) {
            val next = if (chunk.size == size) from.readUpTo(size) else ByteArray(0)
            val nonce = ByteBuffer.allocate(12).putLong(3, index++).put(11, if (next.isEmpty()) 1 else 0).array()
            cipher.init(mode, secretKey, GCMParameterSpec(TAG_BYTES * 8, nonce))
            use(cipher, chunk)
            if (next.isEmpty()) return
            chunk = next
        }
    }

    /** Fewer bytes than [size] only at the end. */
    private fun InputStream.readUpTo(size: Int): ByteArray {
        val bytes = ByteArray(size)
        var count = 0
        while (count < size) {
            val read = read(bytes, count, size - count)
            if (read < 0) return bytes.copyOf(count)
            count += read
        }
        return bytes
    }
}
