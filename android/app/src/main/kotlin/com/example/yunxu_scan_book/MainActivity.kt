package com.example.yunxu_scan_book

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private var scanner: BookCamera? = null
    private var permissionRequest: MethodChannel.Result? = null
    private var tone: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "book/camera")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "directory" -> result.success(filesDir.absolutePath)
                "start" -> {
                    stopCamera()
                    if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                        open(result)
                    } else {
                        permissionRequest = result
                        requestPermissions(arrayOf(Manifest.permission.CAMERA), 321)
                    }
                }
                "stop" -> {
                    stopCamera()
                    result.success(null)
                }
                "capture" -> scanner?.capture(result) ?: result.error("camera", "相機尚未就緒", null)
                "beep" -> {
                    runCatching {
                        if (tone == null) tone = ToneGenerator(AudioManager.STREAM_MUSIC, 75)
                        tone?.startTone(ToneGenerator.TONE_PROP_ACK, 160)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun open(result: MethodChannel.Result) {
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        scanner = BookCamera(this, flutterEngine!!.renderer, channel, result)
        scanner?.start()
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != 321) return
        val result = permissionRequest ?: return
        permissionRequest = null
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            open(result)
        } else {
            result.error("permission", "請在系統設定中允許使用相機", null)
        }
    }

    private fun stopCamera() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        permissionRequest?.error("cancelled", "已取消相機啟動", null)
        permissionRequest = null
        scanner?.close()
        scanner = null
        tone?.release()
        tone = null
    }

    override fun onStop() {
        stopCamera()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stopCamera()
        channel.setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
