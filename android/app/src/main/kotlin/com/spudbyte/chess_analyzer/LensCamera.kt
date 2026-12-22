package com.spudbyte.chess_analyzer

import android.content.Context
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.MeteringRectangle
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import kotlin.math.hypot

/** A back-facing lens. [zoom] is its field of view compared with the main lens (main = 1.0, ultra-wide about 0.6). */
data class Lens(val id: String, val zoom: Double, val sensorOrientation: Int, val canFocus: Boolean)

/** One YUV_420_888 frame, its planes copied out of the camera's buffers. */
class Frame(
    val width: Int,
    val height: Int,
    val y: ByteArray,
    val u: ByteArray,
    val v: ByteArray,
    val yRowStride: Int,
    val uvRowStride: Int,
    val uvPixelStride: Int,
)

/**
 * Shows one back lens at a time on a Flutter texture, and hands its frames to [onFrame] in YUV for the model.
 *
 * Xiaomi phones leave the ultra-wide and macro lenses out of CameraManager.cameraIdList, so CameraX and the Flutter
 * camera plugin never see them. They can still be opened by id, so this class probes the ids directly.
 */
class LensCamera(
    context: Context,
    private val texture: SurfaceTexture,
    private val onFrame: (Frame) -> Unit,
    private val onError: (String) -> Unit,
) {
    private val manager = context.getSystemService(CameraManager::class.java)
    private val previewSurface = Surface(texture)
    private val thread = HandlerThread("LensCamera").apply { start() }
    private val handler = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())

    @Volatile private var device: CameraDevice? = null
    @Volatile private var session: CameraCaptureSession? = null
    @Volatile private var reader: ImageReader? = null
    @Volatile private var currentLensId: String? = null
    // Where the last tap asked to focus, in sensor coordinates; null for continuous focus
    @Volatile private var focusRegion: MeteringRectangle? = null
    private var lastSent = 0L

    /** At most this many frames a second go to Dart; the recorder reads fewer, and copying costs time. */
    var maxFps = 12

    /** Back lenses, main lens first. */
    val lenses: List<Lens> = findBackLenses()

    /** The frame size of the open lens, in sensor orientation. */
    var size: Size? = null
        private set

    /** Shows [lensId] and streams its frames. */
    fun open(lensId: String) {
        if (lensId == currentLensId && device != null) return
        pause()
        currentLensId = lensId
        focusRegion = null
        resume()
    }

    /** Reopens the last lens, e.g. when the app comes back to the foreground. */
    @Suppress("MissingPermission") // MainActivity asks for the permission before the first open().
    fun resume() {
        val lensId = currentLensId ?: return
        if (device != null) return

        val frameSize = frameSize(lensId)
        size = frameSize
        texture.setDefaultBufferSize(frameSize.width, frameSize.height)
        val imageReader = ImageReader.newInstance(frameSize.width, frameSize.height, ImageFormat.YUV_420_888, 3)
        imageReader.setOnImageAvailableListener({ r -> deliver(r) }, handler)
        reader = imageReader

        try {
            manager.openCamera(lensId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    if (lensId != currentLensId || device != null || reader !== imageReader) {
                        camera.close() // Another lens was picked, or the camera paused, in the meantime.
                        return
                    }
                    device = camera
                    startSession(camera, imageReader)
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    if (device == camera) device = null
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    if (device == camera) device = null
                    report("The camera stopped (error $error)")
                }
            }, handler)
        } catch (e: Exception) {
            report("The camera failed to open: ${e.message}")
        }
    }

    /** Releases the camera; [resume] opens the same lens again. */
    fun pause() {
        session?.close()
        device?.close()
        reader?.close()
        session = null
        device = null
        reader = null
    }

    fun release() {
        pause()
        currentLensId = null
        thread.quitSafely()
    }

    @Suppress("DEPRECATION") // The replacement needs API 28; this works everywhere.
    private fun startSession(camera: CameraDevice, imageReader: ImageReader) {
        val targets = listOf(previewSurface, imageReader.surface)
        camera.createCaptureSession(targets, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(newSession: CameraCaptureSession) {
                if (camera != device) return
                session = newSession
                repeat(camera, newSession, imageReader)
            }

            override fun onConfigureFailed(newSession: CameraCaptureSession) =
                report("This lens can't show a preview and frames at ${imageReader.width}x${imageReader.height}")
        }, handler)
    }

    // The steady request: continuous focus, or focus held where the last tap set it
    private fun request(camera: CameraDevice, imageReader: ImageReader) =
        camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(previewSurface)
            addTarget(imageReader.surface)
            val region = focusRegion
            if (region != null) {
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_AUTO)
                set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(region))
            } else if (afModes(camera.id).contains(CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO)) {
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
            }
        }

    private fun repeat(camera: CameraDevice, s: CameraCaptureSession, imageReader: ImageReader) {
        try {
            s.setRepeatingRequest(request(camera, imageReader).build(), null, handler)
        } catch (e: Exception) {
            report("The camera stopped: ${e.message}")
        }
    }

    /**
     * Focuses once on the point ([x], [y]) of the upright picture (0 to 1 across and down) and holds focus there, as a
     * board doesn't move. Returns false when the lens has fixed focus.
     */
    fun focus(x: Double, y: Double): Boolean {
        val camera = device ?: return false
        val s = session ?: return false
        val imageReader = reader ?: return false
        if (!afModes(camera.id).contains(CameraMetadata.CONTROL_AF_MODE_AUTO)) return false
        val info = characteristics(camera.id)
        val sensor = info.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)!!
        // Turn the upright point back to the sensor's orientation
        val (sx, sy) = when (info.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90) {
            90 -> y to 1 - x
            180 -> 1 - x to 1 - y
            270 -> 1 - y to x
            else -> x to y
        }
        val half = sensor.width() / 20
        val cx = (sensor.left + sx * sensor.width()).toInt()
        val cy = (sensor.top + sy * sensor.height()).toInt()
        val rect = Rect(
            (cx - half).coerceIn(sensor.left, sensor.right - 2 * half),
            (cy - half).coerceIn(sensor.top, sensor.bottom - 2 * half),
            0, 0,
        ).apply { right = left + 2 * half; bottom = top + 2 * half }
        val region = MeteringRectangle(rect, MeteringRectangle.METERING_WEIGHT_MAX - 1)
        focusRegion = region
        try {
            s.stopRepeating()
            // Cancel any focus in progress, then start a new one on the region
            val trigger = request(camera, imageReader)
            trigger.set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_CANCEL)
            s.capture(trigger.build(), null, handler)
            trigger.set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_START)
            s.capture(trigger.build(), null, handler)
            repeat(camera, s, imageReader)
        } catch (e: Exception) {
            report("Focusing failed: ${e.message}")
        }
        return true
    }

    private fun afModes(id: String) =
        characteristics(id).get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)?.toList() ?: emptyList()

    // Copies the latest frame out and sends it on, at most maxFps a second
    private fun deliver(r: ImageReader) {
        val image = try {
            r.acquireLatestImage()
        } catch (e: IllegalStateException) {
            null // Closed while pausing
        } ?: return
        try {
            image.use { sendOn(it) }
        } catch (e: IllegalStateException) {
            // The reader was closed while the frame was copied
        }
    }

    private fun sendOn(it: android.media.Image) {
        run {
            val now = SystemClock.elapsedRealtime()
            if (now - lastSent < 1000 / maxFps) return
            lastSent = now
            val p = it.planes
            fun copy(i: Int) = ByteArray(p[i].buffer.remaining()).also { bytes -> p[i].buffer.get(bytes) }
            val frame = Frame(it.width, it.height, copy(0), copy(1), copy(2),
                p[0].rowStride, p[1].rowStride, p[1].pixelStride)
            main.post { onFrame(frame) }
        }
    }

    private fun report(message: String) {
        main.post { onError(message) }
    }

    /** The largest 4:3 size up to 1280 wide that both the preview and the frame reader take, so every lens fills the
     *  same frame and the model's input stays cheap to make. */
    private fun frameSize(lensId: String): Size {
        val map = characteristics(lensId).get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)!!
        val yuv = map.getOutputSizes(ImageFormat.YUV_420_888).toSet()
        val both = map.getOutputSizes(SurfaceTexture::class.java).filter { it in yuv }
        return both.filter { it.width * 3 == it.height * 4 && it.width <= 1280 }.maxByOrNull { it.width }
            ?: both.filter { it.width <= 1280 }.maxByOrNull { it.width * it.height }
            ?: yuv.minBy { it.width * it.height }
    }

    private fun findBackLenses(): List<Lens> {
        // The listed ids plus the hidden ones Xiaomi leaves out
        val ids = (manager.cameraIdList.toList() + (0..9).map { it.toString() }).distinct()

        val backLenses = ids.mapNotNull { id ->
            val info = runCatching { characteristics(id) }.getOrNull() ?: return@mapNotNull null
            val isBack = info.get(CameraCharacteristics.LENS_FACING) == CameraMetadata.LENS_FACING_BACK
            val isLogical = info.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
                ?.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_LOGICAL_MULTI_CAMERA) == true
            if (isBack && !isLogical) id to info else null
        }
            // Some phones list the same lens twice under different ids
            .distinctBy { (_, info) -> focalLength(info) to sensorDiagonal(info) }

        val main = backLenses.firstOrNull()?.second ?: return emptyList()
        return backLenses.map { (id, info) ->
            Lens(
                id = id,
                zoom = fieldOfView(main) / fieldOfView(info),
                sensorOrientation = info.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90,
                canFocus = afModes(id).contains(CameraMetadata.CONTROL_AF_MODE_AUTO),
            )
        }
    }

    private fun characteristics(id: String) = manager.getCameraCharacteristics(id)

    private fun focalLength(info: CameraCharacteristics) =
        info.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)!!.first().toDouble()

    private fun sensorDiagonal(info: CameraCharacteristics): Double {
        val size = info.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)!!
        return hypot(size.width.toDouble(), size.height.toDouble())
    }

    /** Bigger means wider. Only meaningful compared between lenses. */
    private fun fieldOfView(info: CameraCharacteristics) = sensorDiagonal(info) / focalLength(info)
}
