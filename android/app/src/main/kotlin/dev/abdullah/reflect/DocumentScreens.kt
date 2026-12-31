package dev.abdullah.reflect

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** The system screens that pick, open, share and save files of any type. */
class DocumentScreens(private val activity: ComponentActivity) {
    private val picker =
        activity.registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), ::onPicked)
    private val creator = activity.registerForActivityResult(CreateDocument(), ::onCreated)

    // One thread, so a question about an interrupted pick waits for its files.
    private val files = Executors.newSingleThreadExecutor()

    /** The Dart calls waiting for a screen; null after the app was stopped behind it. */
    private var picking: MethodChannel.Result? = null
    private var creating: MethodChannel.Result? = null

    /** The Dart call waiting for the user to come back from another app. */
    private var away: MethodChannel.Result? = null

    /** Picked for an app that was stopped meanwhile. Touched only on [files]. */
    private var interrupted = emptyList<Map<String, String>>()

    init {
        activity.lifecycle.addObserver(
            LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_RESUME) {
                    away?.success(null)
                    away = null
                }
            },
        )
    }

    fun attach(messenger: BinaryMessenger) =
        MethodChannel(messenger, "reflect/documents").setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> {
                    picking = result
                    launch(picker, arrayOf("*/*"), result) { picking = null }
                }
                "takeInterrupted" -> files.execute {
                    val picked = interrupted
                    interrupted = emptyList()
                    activity.runOnUiThread { result.success(picked) }
                }
                "create" -> {
                    creating = result
                    launch(creator, NewDocument(call.text("name"), call.text("type")), result) { creating = null }
                }
                "discard" -> files.execute {
                    discard(Uri.parse(call.text("uri")))
                    activity.runOnUiThread { result.success(null) }
                }
                "open" -> leaveFor(
                    Intent(Intent.ACTION_VIEW).setDataAndType(address(call), call.text("type")).grantReading(),
                    result,
                )
                "share" -> leaveFor(shareSheet(call), result)
                else -> result.notImplemented()
            }
        }

    private fun <I> launch(
        launcher: ActivityResultLauncher<I>,
        input: I,
        result: MethodChannel.Result,
        forget: () -> Unit,
    ) = try {
        launcher.launch(input)
    } catch (e: ActivityNotFoundException) {
        forget()
        result.error("no_app", e.message, null)
    }

    private fun onPicked(uris: List<Uri>) {
        val call = picking
        picking = null
        files.execute {
            try {
                val picked = uris.map(::describe)
                if (call == null) interrupted = picked else activity.runOnUiThread { call.success(picked) }
            } catch (e: Exception) {
                // Another app's file provider can throw anything. With no call
                // waiting, the user is back at the unlock screen and picks
                // again; their files are where they were.
                if (call != null) activity.runOnUiThread { call.error("unreadable", e.message, null) }
            }
        }
    }

    private fun describe(uri: Uri): Map<String, String> {
        val resolver = activity.contentResolver
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: throw IOException("No name for $uri")
        // Many providers know a file's type only by its name, and some say
        // just that it is a file.
        val type = resolver.getType(uri)?.takeIf { it != ANY_FILE }
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(File(name).extension.lowercase())
            ?: ANY_FILE
        return mapOf("uri" to uri.toString(), "name" to name, "type" to type)
    }

    private fun onCreated(uri: Uri?) {
        val call = creating
        creating = null
        when {
            call != null -> call.success(uri?.toString())
            // Nothing is left to write into it: an empty file with the name of
            // the user's own would look like a saved copy.
            uri != null -> files.execute { discard(uri) }
        }
    }

    private fun discard(uri: Uri) = try {
        DocumentsContract.deleteDocument(activity.contentResolver, uri)
    } catch (e: Exception) {
        // Not every provider lets a file be deleted.
        false
    }

    private fun shareSheet(call: MethodCall): Intent {
        val address = address(call)
        val send = Intent(Intent.ACTION_SEND)
            .setType(call.text("type"))
            .putExtra(Intent.EXTRA_STREAM, address)
            .putExtra(Intent.EXTRA_SUBJECT, call.text("subject"))
            .grantReading()
        // Access to an extra is only given for what is also in the clip data.
        send.clipData = ClipData.newRawUri(null, address)
        return Intent.createChooser(send, null)
    }

    private fun address(call: MethodCall): Uri = FileProvider.getUriForFile(
        activity,
        "${activity.packageName}.handoff",
        File(call.text("path")),
        call.text("name"),
    )

    private fun leaveFor(intent: Intent, result: MethodChannel.Result) = try {
        activity.startActivity(intent)
        away = result
    } catch (e: ActivityNotFoundException) {
        result.error("no_app", e.message, null)
    }

    private fun Intent.grantReading() = addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)

    private fun MethodCall.text(name: String) = argument<String>(name)!!

    private companion object {
        const val ANY_FILE = "application/octet-stream"
    }
}

/** Lets another app read the one file Reflect hands it, under its real name. */
class HandoffProvider : FileProvider()

private class NewDocument(val name: String, val type: String)

private class CreateDocument : ActivityResultContract<NewDocument, Uri?>() {
    override fun createIntent(context: Context, input: NewDocument) = Intent(Intent.ACTION_CREATE_DOCUMENT)
        .addCategory(Intent.CATEGORY_OPENABLE)
        .setType(input.type)
        .putExtra(Intent.EXTRA_TITLE, input.name)

    override fun parseResult(resultCode: Int, intent: Intent?): Uri? = intent?.data
}
