package com.spudbyte.chess_analyzer

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

private const val ALERT_MS = 1200

/**
 * The alert sound, and [LensCamera] over two channels:
 * - "chess_analyzer/lens" (methods): start asks for the camera permission and returns the texture id and the back
 *   lenses; open(lensId) shows a lens and returns its frame size; pause and resume release and reopen it.
 * - "chess_analyzer/frames" (events): each frame's YUV planes, and errors.
 */
class MainActivity : FlutterActivity() {
    private var camera: LensCamera? = null
    private var textureId = 0L
    private var frames: EventChannel.EventSink? = null
    private var waitingForPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "chess_analyzer/alert")
            .setMethodCallHandler { call, result ->
                if (call.method == "play") {
                    playAlert()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        val texture = flutterEngine.renderer.createSurfaceTexture()
        textureId = texture.id()
        val lensCamera = LensCamera(this, texture.surfaceTexture(),
            onFrame = { f ->
                frames?.success(mapOf(
                    "width" to f.width, "height" to f.height, "y" to f.y, "u" to f.u, "v" to f.v,
                    "yRowStride" to f.yRowStride, "uvRowStride" to f.uvRowStride, "uvPixelStride" to f.uvPixelStride,
                ))
            },
            onError = { message -> frames?.error("camera", message, null) })
        camera = lensCamera

        EventChannel(messenger, "chess_analyzer/frames").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                frames = events
            }

            override fun onCancel(arguments: Any?) {
                frames = null
            }
        })

        MethodChannel(messenger, "chess_analyzer/lens").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> start(result)
                "open" -> {
                    lensCamera.open(call.argument<String>("lensId")!!)
                    val size = lensCamera.size
                    result.success(mapOf("width" to size?.width, "height" to size?.height))
                }
                "focus" -> result.success(lensCamera.focus(call.argument<Double>("x")!!, call.argument<Double>("y")!!))
                "pause" -> {
                    lensCamera.pause()
                    result.success(null)
                }
                "resume" -> {
                    lensCamera.resume()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            result.success(cameraInfo())
        } else {
            waitingForPermission = result
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 0)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val result = waitingForPermission ?: return
        waitingForPermission = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            result.success(cameraInfo())
        } else {
            result.error("no_permission", "The camera permission was refused", null)
        }
    }

    private fun cameraInfo() = mapOf(
        "textureId" to textureId,
        "lenses" to (camera?.lenses ?: emptyList()).map {
            mapOf("id" to it.id, "zoom" to it.zoom, "sensorOrientation" to it.sensorOrientation, "canFocus" to it.canFocus)
        },
    )

    override fun onDestroy() {
        camera?.release()
        camera = null
        super.onDestroy()
    }

    // On the media volume, which the volume buttons change while the app is open
    private fun playAlert() {
        val tone = try {
            ToneGenerator(AudioManager.STREAM_MUSIC, ToneGenerator.MAX_VOLUME)
        } catch (e: RuntimeException) {
            return // The phone has no free audio track; the vibration and the banner remain
        }
        tone.startTone(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, ALERT_MS)
        Handler(Looper.getMainLooper()).postDelayed({ tone.release() }, ALERT_MS + 200L)
    }
}
