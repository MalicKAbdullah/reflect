package dev.abdullah.reflect

import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** Lets the user pick a backup and hands the app its own copy of the file. */
class BackupFilePicker(private val activity: ComponentActivity) {
    private val launcher = activity.registerForActivityResult(ActivityResultContracts.OpenDocument(), ::onPicked)

    // One thread, so a question about an interrupted pick waits for its copy.
    private val files = Executors.newSingleThreadExecutor()

    /** The Dart call waiting for the picker; null after the app was stopped behind it. */
    private var waiting: MethodChannel.Result? = null

    /** Picked for an app that was stopped meanwhile. Touched only on [files]. */
    private var interrupted: String? = null

    fun attach(messenger: BinaryMessenger) =
        MethodChannel(messenger, "reflect/backup_file").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> {
                    waiting = result
                    // Backups come back from mail and cloud apps under any type.
                    launcher.launch(arrayOf("*/*"))
                }
                "takeInterrupted" -> files.execute {
                    val path = interrupted
                    interrupted = null
                    activity.runOnUiThread { result.success(path) }
                }
                else -> result.notImplemented()
            }
        }

    private fun onPicked(uri: Uri?) {
        val call = waiting
        waiting = null
        if (uri == null) {
            call?.success(null)
            return
        }
        files.execute {
            try {
                val path = copy(uri).path
                if (call == null) interrupted = path else activity.runOnUiThread { call.success(path) }
            } catch (e: IOException) {
                // With no call waiting, the user is back at the unlock screen
                // and picks again; their file is where it was.
                if (call != null) activity.runOnUiThread { call.error("unreadable", e.message, null) }
            }
        }
    }

    private fun copy(uri: Uri): File {
        val target = File(activity.cacheDir, "picked.rfbackup")
        val source = activity.contentResolver.openInputStream(uri) ?: throw IOException("No content at $uri")
        source.use { from -> target.outputStream().use { from.copyTo(it) } }
        return target
    }
}
