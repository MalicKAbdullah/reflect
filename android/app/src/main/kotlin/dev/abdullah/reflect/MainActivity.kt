package dev.abdullah.reflect

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    // Registered with the activity, before it starts: that is what lets
    // Android deliver a result to an app it had stopped behind the picker.
    private val backupFile = BackupFilePicker(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        backupFile.attach(flutterEngine.dartExecutor.binaryMessenger)
    }
}
