package com.example.yunxu_scan_book

import android.Manifest
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.ExifInterface
import io.flutter.plugin.common.MethodCall
import java.io.File
import kotlin.concurrent.thread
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
    private class Export(
        val paths: List<String>, val split: Double, val rtl: Boolean, val result: MethodChannel.Result
    )
    private var export: Export? = null
    private var tone: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "book/camera")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "exportPdf" -> chooseDestination(call, result)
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

    private fun chooseDestination(call: MethodCall, result: MethodChannel.Result) {
        if (export != null) return result.error("busy", "正在匯出 PDF", null)
        val paths = call.argument<List<String>>("paths")
        val split = call.argument<Number>("split")?.toDouble() ?: 0.0
        if (paths.isNullOrEmpty() || (split != 0.0 && split !in 0.2..0.8)) {
            return result.error("pdf", "請確認照片及分頁位置", null)
        }
        export = Export(paths, split, call.argument<Boolean>("rtl") == true, result)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/pdf")
            .putExtra(Intent.EXTRA_TITLE, "雲序掃書-${System.currentTimeMillis()}.pdf")
        try {
            startActivityForResult(intent, 322)
        } catch (_: Exception) {
            export = null
            result.error("pdf", "無法開啟系統檔案選擇器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 322) return super.onActivityResult(requestCode, resultCode, data)
        val task = export ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            export = null
            return task.result.success(false)
        }
        thread(name = "book-pdf") {
            val failure = try {
                val scans = File(filesDir, "scans").canonicalPath + File.separator
                checkNotNull(contentResolver.openOutputStream(uri, "w")).buffered().use { stream ->
                    val pdf = ScanPdf(stream)
                    for (path in task.paths) {
                        val file = File(path).canonicalFile
                        require(file.path.startsWith(scans) && file.extension == "jpg")
                        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeFile(file.path, bounds)
                        require(bounds.outMimeType == "image/jpeg")
                        val orientation = ExifInterface(file.path)
                            .getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                        pdf.append(file, bounds.outWidth, bounds.outHeight, orientation, task.split, task.rtl)
                    }
                    pdf.finish()
                }
                null
            } catch (error: Exception) {
                error
            }
            runOnUiThread {
                if (export === task) {
                    export = null
                    if (failure == null) task.result.success(true)
                    else task.result.error("pdf", "無法匯出 PDF，請檢查照片及儲存空間", failure.message)
                }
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
        export?.result?.error("pdf", "匯出中斷", null)
        export = null
        channel.setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
