package dev.abdullah.reflect

import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    // Registered with the activity, before it starts: that is what lets
    // Android deliver a result to an app it had stopped behind the picker.
    private val backupFile = BackupFilePicker(this)
    private val documents = DocumentScreens(this)

    private val fileCipher = FileCipher(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        backupFile.attach(messenger)
        documents.attach(messenger)
        fileCipher.attach(messenger)
        MethodChannel(messenger, "reflect/window").setMethodCallHandler { call, result ->
            when (call.method) {
                "keepScreenOn" -> {
                    if (call.arguments as Boolean) {
                        window.addFlags(FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
