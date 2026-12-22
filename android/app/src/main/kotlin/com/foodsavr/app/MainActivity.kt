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
      CHECKOUT_SCREEN_CHANNEL
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "acquireWakeLock" -> {
          acquireCheckoutWakeLock()
          result.success(null)
        }
        "releaseWakeLock" -> {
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
    private const val CHECKOUT_SCREEN_CHANNEL = "com.foodsavr.app/checkout_screen"
    private const val CHECKOUT_BRIGHTNESS = 0.85f
  }
}
