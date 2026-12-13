package com.example.yunxu_scan_book

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import kotlin.math.abs

// Each start owns its callbacks and outputs. Late callbacks from a previous
// session cannot complete a new shutter request.
internal class BookCamera(
    private val context: Context,
    private val registry: TextureRegistry,
    private val channel: MethodChannel,
    private var starting: MethodChannel.Result?
) {
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("BookImages").apply { start() }
    private val images = Handler(thread.looper)
    private var texture: TextureRegistry.SurfaceTextureEntry? = null
    private var preview: Surface? = null
    private var frames: ImageReader? = null
    private var photos: ImageReader? = null
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var capturing: MethodChannel.Result? = null
    private var orientation = 0
    private var lastSample = 0L
    private var closed = false

    @SuppressLint("MissingPermission") // MainActivity checks the grant before opening.
    fun start() = guarded {
        val manager = checkNotNull(context.getSystemService(CameraManager::class.java))
        val id = manager.cameraIdList.firstOrNull {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] ==
                CameraCharacteristics.LENS_FACING_BACK
        } ?: error("找不到後置相機")
        val info = manager.getCameraCharacteristics(id)
        orientation = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 90
        val sizes = checkNotNull(info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP])
        val photo = sizes.getOutputSizes(ImageFormat.JPEG).maxBy { it.width * it.height }
        fun select(options: Array<Size>, target: Int): Size {
            val ratio = photo.width.toDouble() / photo.height
            return options.filter { it.width <= 1920 && it.height <= 1080 }
                .ifEmpty { options.toList() }
                .minBy { abs(it.width.toDouble() / it.height - ratio) * 4000 + abs(it.width - target) }
        }
        val size = select(sizes.getOutputSizes(SurfaceTexture::class.java), 1280)
        val sample = select(sizes.getOutputSizes(ImageFormat.YUV_420_888), 640)
        val entry = registry.createSurfaceTexture()
        texture = entry
        entry.surfaceTexture().setDefaultBufferSize(size.width, size.height)
        preview = Surface(entry.surfaceTexture())
        frames = ImageReader.newInstance(sample.width, sample.height, ImageFormat.YUV_420_888, 2)
        frames!!.setOnImageAvailableListener(::sampleFrame, images)
        photos = ImageReader.newInstance(photo.width, photo.height, ImageFormat.JPEG, 2)
        photos!!.setOnImageAvailableListener(::savePhoto, images)
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(device: CameraDevice) {
                if (closed) return device.close()
                camera = device
                guarded { configure(device, size) }
            }

            override fun onDisconnected(device: CameraDevice) = disconnected(device)
            override fun onError(device: CameraDevice, error: Int) = disconnected(device)
        }, main)
        main.postDelayed({ if (starting != null) close("相機啟動逾時") }, 12000)
    }

    private fun disconnected(device: CameraDevice) {
        device.close()
        close("相機連線中斷")
    }

    @Suppress("DEPRECATION") // The list-based overload also supports API 24–27.
    private fun configure(device: CameraDevice, size: Size) {
        val view = preview!!
        val analysis = frames!!.surface
        val outputs = listOf(view, analysis, photos!!.surface)
        device.createCaptureSession(outputs, object : CameraCaptureSession.StateCallback() {
            override fun onConfigureFailed(value: CameraCaptureSession) = close("無法設定相機預覽")

            override fun onConfigured(value: CameraCaptureSession) {
                if (closed) return value.close()
                session = value
                guarded {
                    val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                    request.addTarget(view)
                    request.addTarget(analysis)
                    value.setRepeatingRequest(request.build(), null, main)
                    val swap = orientation % 180 != 0
                    starting?.success(mapOf(
                        "texture" to texture!!.id(),
                        "width" to if (swap) size.height else size.width,
                        "height" to if (swap) size.width else size.height,
                        "quarterTurns" to orientation / 90
                    ))
                    starting = null
                }
            }
        }, main)
    }

    private fun sampleFrame(reader: ImageReader) = guardedImage {
        reader.acquireLatestImage()?.use { image ->
            val now = SystemClock.elapsedRealtime()
            if (now - lastSample < 120) return@use
            lastSample = now
            val plane = image.planes[0]
            val y = plane.buffer
            val data = ByteArray(160 * 120)
            for (row in 0 until 120) {
                val base = (row * image.height / 120) * plane.rowStride
                for (col in 0 until 160) {
                    data[row * 160 + col] = y.get(base + (col * image.width / 160) * plane.pixelStride)
                }
            }
            main.post { if (!closed && starting == null) channel.invokeMethod("frame", data) }
        }
    }

    fun capture(result: MethodChannel.Result) {
        val active = session
        if (closed || active == null || capturing != null) {
            return result.error("camera", "相機尚未就緒或正在拍攝", null)
        }
        capturing = result
        guarded {
            val request = active.device.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE)
            request.addTarget(photos!!.surface)
            request.set(CaptureRequest.JPEG_ORIENTATION, orientation)
            active.capture(request.build(), object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureFailed(
                    session: CameraCaptureSession,
                    request: CaptureRequest,
                    failure: CaptureFailure
                ) {
                    if (capturing === result) close("拍攝失敗")
                }
            }, main)
            main.postDelayed({ if (capturing === result) close("拍攝逾時") }, 10000)
        }
    }

    private fun savePhoto(reader: ImageReader) = guardedImage {
        reader.acquireNextImage()?.use { image ->
            val buffer = image.planes[0].buffer
            val file = File.createTempFile("scan-", ".jpg", context.cacheDir)
            try {
                file.outputStream().channel.use { output ->
                    while (buffer.hasRemaining()) output.write(buffer)
                }
            } catch (error: Exception) {
                file.delete()
                throw error
            }
            main.post {
                if (closed || capturing == null) file.delete()
                capturing?.success(file.absolutePath)
                capturing = null
            }
        }
    }

    private fun guardedImage(block: () -> Unit) {
        try {
            block()
        } catch (error: Exception) {
            main.post { close(error.message ?: "影像處理失敗") }
        }
    }

    private fun guarded(block: () -> Unit) {
        try {
            block()
        } catch (error: Exception) {
            close(error.message ?: "無法使用相機")
        }
    }

    fun close(reason: String? = null) {
        if (closed) return
        closed = true
        if (reason != null && starting == null) channel.invokeMethod("error", reason)
        starting?.error("camera", reason ?: "相機已關閉", null)
        capturing?.error("camera", reason ?: "相機已關閉", null)
        starting = null
        capturing = null
        session?.close()
        camera?.close()
        images.post {
            frames?.close()
            photos?.close()
            thread.quitSafely()
        }
        preview?.release()
        texture?.release()
    }
}
