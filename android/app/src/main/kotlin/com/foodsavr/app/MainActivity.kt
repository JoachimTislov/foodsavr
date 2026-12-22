package com.foodsavr.app

import android.content.Intent
import android.net.Uri
import android.view.WindowManager
import com.foodsavr.app.widget.LoyaltyCardWidgetProvider
import com.foodsavr.app.widget.LoyaltyWidgetStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  private var previousScreenBrightness: Float? = null

  override fun getInitialRoute(): String? {
    return resolveCardsRouteFromIntent(intent) ?: super.getInitialRoute()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    val route = resolveCardsRouteFromIntent(intent)
    if (route != null) {
      flutterEngine?.navigationChannel?.pushRouteInformation(route)
    }
  }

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

    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      LOYALTY_WIDGET_CHANNEL
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "updateWidgetPayload" -> {
          val payloadJson = call.argument<String>("payloadJson")
          if (!payloadJson.isNullOrBlank()) {
            LoyaltyWidgetStore.writePayloadJson(applicationContext, payloadJson)
          } else {
            LoyaltyWidgetStore.clear(applicationContext)
          }
          LoyaltyCardWidgetProvider.requestUpdateAll(applicationContext)
          result.success(null)
        }
        "clearWidgetPayload" -> {
          LoyaltyWidgetStore.clear(applicationContext)
          LoyaltyCardWidgetProvider.requestUpdateAll(applicationContext)
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun resolveCardsRouteFromIntent(intent: Intent?): String? {
    val data = intent?.data ?: return null
    if (!"foodsavr".equals(data.scheme, ignoreCase = true)) return null
    if (!"cards".equals(data.host, ignoreCase = true)) return null
    val builder = Uri.Builder().path("/cards")
    val source = data.getQueryParameter("source")?.trim()
    if (!source.isNullOrEmpty()) {
      builder.appendQueryParameter("source", source)
    }
    val card = data.getQueryParameter("card")?.trim()
    if (!card.isNullOrEmpty()) {
      builder.appendQueryParameter("card", card)
    }
    return builder.build().toString()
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
    private const val LOYALTY_WIDGET_CHANNEL = "com.foodsavr.app/loyalty_widget"
    private const val CHECKOUT_BRIGHTNESS = 0.85f
  }
}
