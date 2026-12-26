package com.example.smart_scarecrow

import io.flutter.embedding.android.FlutterActivity

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "smart_scarecrow/pi_wifi")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") {
                    result.notImplemented()
                } else {
                    result.success(runCatching {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("http://10.42.27.1:8787/")))
                    }.isSuccess)
                }
            }
    }
}
