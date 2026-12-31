package com.kuhy.book_guard_app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    /** image_picker starts the camera here (Camera.kt). */
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) =
        super.startActivityForResult(Camera.aim(intent, packageManager), requestCode, options)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TesseractChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }
}
