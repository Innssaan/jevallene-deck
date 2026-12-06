package app.jevallene.jevallene_deck

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // This window's own brightness: no permission needed, and the phone's setting stays as it was.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jevallene/screen").setMethodCallHandler { call, result ->
            val level = call.arguments as? Int
            if (call.method != "brightness" || level == null) return@setMethodCallHandler result.notImplemented()
            window.attributes = window.attributes.apply {
                screenBrightness = if (level < 0) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else level.coerceIn(1, 100) / 100f
            }
            result.success(null)
        }
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A control deck stays lit while it is in front, like the hardware.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
}
