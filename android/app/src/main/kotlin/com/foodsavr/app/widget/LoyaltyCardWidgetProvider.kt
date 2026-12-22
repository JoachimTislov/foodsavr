package com.foodsavr.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import com.foodsavr.app.MainActivity
import com.foodsavr.app.R

/**
 * Android home-screen widget displaying the active loyalty card's offline
 * static EAN-13 barcode or a deep-link prompt for live rotating QR cards.
 */
class LoyaltyCardWidgetProvider : AppWidgetProvider() {

  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray
  ) {
    for (appWidgetId in appWidgetIds) {
      updateWidget(context, appWidgetManager, appWidgetId)
    }
  }

  override fun onReceive(context: Context, intent: Intent) {
    super.onReceive(context, intent)
    if (intent.action == ACTION_CYCLE_CARD) {
      LoyaltyWidgetStore.cycleNextCard(context)
      requestUpdateAll(context)
    }
  }

  companion object {
    const val ACTION_CYCLE_CARD = "com.foodsavr.app.widget.ACTION_CYCLE_CARD"

    fun requestUpdateAll(context: Context) {
      val manager = AppWidgetManager.getInstance(context)
      val component = ComponentName(context, LoyaltyCardWidgetProvider::class.java)
      val appWidgetIds = manager.getAppWidgetIds(component)
      for (appWidgetId in appWidgetIds) {
        updateWidget(context, manager, appWidgetId)
      }
    }

    private fun updateWidget(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetId: Int
    ) {
      val payload = LoyaltyWidgetStore.readPayload(context)
      val card = LoyaltyWidgetStore.activeCard(payload)
      val views = RemoteViews(context.packageName, R.layout.loyalty_card_widget)

      if (card == null) {
        views.setViewVisibility(R.id.widget_empty_container, View.VISIBLE)
        views.setViewVisibility(R.id.widget_card_container, View.GONE)
        val openCardsIntent = buildOpenCardsPendingIntent(
          context = context,
          deepLinkUri = "foodsavr://cards",
          requestCode = appWidgetId
        )
        views.setOnClickPendingIntent(R.id.widget_root, openCardsIntent)
        appWidgetManager.updateAppWidget(appWidgetId, views)
        return
      }

      views.setViewVisibility(R.id.widget_empty_container, View.GONE)
      views.setViewVisibility(R.id.widget_card_container, View.VISIBLE)
      views.setTextViewText(R.id.widget_chain_name, card.chainName)

      val hasMultipleCards = (payload?.cards?.size ?: 0) > 1
      views.setViewVisibility(
        R.id.widget_cycle_button,
        if (hasMultipleCards) View.VISIBLE else View.GONE
      )
      if (hasMultipleCards) {
        views.setOnClickPendingIntent(
          R.id.widget_cycle_button,
          buildCyclePendingIntent(context, appWidgetId)
        )
      }

      val ean13 = card.staticEan13
      val bitmap = ean13?.let { Ean13BitmapRenderer.renderBitmap(it) }
      if (ean13 != null && bitmap != null) {
        views.setViewVisibility(R.id.widget_barcode_image, View.VISIBLE)
        views.setImageViewBitmap(R.id.widget_barcode_image, bitmap)
        views.setViewVisibility(R.id.widget_ean_digits, View.VISIBLE)
        views.setTextViewText(R.id.widget_ean_digits, formatEan13(ean13))
        views.setViewVisibility(R.id.widget_rotating_hint, View.GONE)
      } else {
        views.setViewVisibility(R.id.widget_barcode_image, View.GONE)
        views.setViewVisibility(R.id.widget_ean_digits, View.GONE)
        views.setViewVisibility(R.id.widget_rotating_hint, View.VISIBLE)
        views.setTextViewText(
          R.id.widget_rotating_hint,
          context.getString(R.string.loyalty_widget_tap_for_qr)
        )
      }

      val tapPendingIntent = buildOpenCardsPendingIntent(
        context = context,
        deepLinkUri = card.deepLinkUri,
        requestCode = appWidgetId * 31 + card.cardId.hashCode()
      )
      views.setOnClickPendingIntent(R.id.widget_card_tap_area, tapPendingIntent)
      views.setOnClickPendingIntent(R.id.widget_root, tapPendingIntent)

      appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    private fun buildOpenCardsPendingIntent(
      context: Context,
      deepLinkUri: String,
      requestCode: Int
    ): PendingIntent {
      val intent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLinkUri), context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
      }
      return PendingIntent.getActivity(
        context,
        requestCode,
        intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
      )
    }

    private fun buildCyclePendingIntent(context: Context, appWidgetId: Int): PendingIntent {
      val intent = Intent(context, LoyaltyCardWidgetProvider::class.java).apply {
        action = ACTION_CYCLE_CARD
      }
      return PendingIntent.getBroadcast(
        context,
        appWidgetId,
        intent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
      )
    }

    private fun formatEan13(digits: String): String {
      if (digits.length != 13) return digits
      return "${digits[0]} ${digits.substring(1, 7)} ${digits.substring(7, 13)}"
    }
  }
}
