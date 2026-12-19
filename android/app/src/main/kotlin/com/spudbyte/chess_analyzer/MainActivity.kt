package com.spudbyte.chess_analyzer

import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val ALERT_MS = 1200

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chess_analyzer/alert")
            .setMethodCallHandler { call, result ->
                if (call.method == "play") {
                    playAlert()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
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
