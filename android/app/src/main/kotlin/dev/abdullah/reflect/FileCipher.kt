package dev.abdullah.reflect

import android.app.Activity
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.Executors

/** Encrypts and decrypts attached files, between the app's own files and any `content:` address. */
class FileCipher(private val activity: Activity) {
    private val workers = Executors.newCachedThreadPool()

    fun attach(messenger: BinaryMessenger) =
        MethodChannel(messenger, "reflect/file_cipher").setMethodCallHandler { call, result ->
            val key = call.argument<ByteArray>("key")!!
            when (call.method) {
                "seal" -> run(result) {
                    seal(Uri.parse(call.argument<String>("from")!!), File(call.argument<String>("to")!!), key)
                }
                "unseal" -> run(result) {
                    unseal(File(call.argument<String>("from")!!), call.argument<String>("to")?.let(Uri::parse), key)
                    null
                }
                else -> result.notImplemented()
            }
        }

    private fun run(result: MethodChannel.Result, work: () -> Any?) = workers.execute {
        try {
            val answer = work()
            activity.runOnUiThread { result.success(answer) }
        } catch (e: DamagedStreamException) {
            activity.runOnUiThread { result.error("damaged", e.message, null) }
        } catch (e: Exception) {
            // Another app's file provider can throw anything.
            activity.runOnUiThread { result.error("failed", e.message, null) }
        }
    }

    private fun seal(from: Uri, to: File, key: ByteArray): Long {
        val source = activity.contentResolver.openInputStream(from) ?: throw IOException("No content at $from")
        return source.use { input ->
            FileOutputStream(to).use { output ->
                SealedStream.seal(input, output, key).also { output.fd.sync() }
            }
        }
    }

    private fun unseal(from: File, to: Uri?, key: ByteArray) = from.inputStream().use { input ->
        if (to == null) return@use SealedStream.unseal(input, null, key)
        val target = activity.contentResolver.openOutputStream(to, "wt") ?: throw IOException("Cannot write to $to")
        target.use { SealedStream.unseal(input, it, key) }
    }
}
