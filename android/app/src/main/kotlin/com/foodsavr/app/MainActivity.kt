package com.foodsavr.app

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  private var previousScreenBrightness: Float? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      SCREEN_WAKE_LOCK_CHANNEL
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "acquire" -> {
          acquireCheckoutWakeLock()
          result.success(null)
        }
        "release" -> {
          releaseCheckoutWakeLock()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun acquireCheckoutWakeLock() {
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    val params = window.attributes
    if (previousScreenBrightness == null) {
      previousScreenBrightness = params.screenBrightness
    }
    if (params.screenBrightness < CHECKOUT_BRIGHTNESS) {
      params.screenBrightness = CHECKOUT_BRIGHTNESS
      window.attributes = params
    }
  }

  private fun releaseCheckoutWakeLock() {
    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    val savedBrightness = previousScreenBrightness
    previousScreenBrightness = null
    if (savedBrightness != null) {
      val params = window.attributes
      params.screenBrightness = savedBrightness
      window.attributes = params
    }
  }

  companion object {
    private const val SCREEN_WAKE_LOCK_CHANNEL = "com.foodsavr.app/screen_wake_lock"
    private const val CHECKOUT_BRIGHTNESS = 0.85f
  }
}
