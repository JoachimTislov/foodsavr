package com.foodsavr.app.widget

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class WidgetCardSnapshot(
  val cardId: String,
  val sourceId: String?,
  val chainName: String,
  val staticEan13: String?,
  val isRotatingQr: Boolean,
  val deepLinkUri: String
)

data class WidgetPayload(
  val schemaVersion: Int,
  val activeCardId: String?,
  val cards: List<WidgetCardSnapshot>
)

/**
 * SharedPreferences-backed store for sanitized home-screen widget payloads.
 *
 * Only non-sensitive display metadata and validated static EAN-13 barcodes
 * are stored here. OAuth tokens and short-TTL rotating QR values are never
 * written to widget storage.
 */
object LoyaltyWidgetStore {
  const val PREFS_NAME = "foodsavr_loyalty_widget_prefs"
  const val PAYLOAD_KEY = "loyalty_widget_payload_v1"

  fun writePayloadJson(context: Context, payloadJson: String) {
    val sanitized = sanitizeJson(payloadJson)
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    if (sanitized == null) {
      prefs.edit().remove(PAYLOAD_KEY).apply()
      return
    }
    prefs.edit().putString(PAYLOAD_KEY, sanitized).apply()
  }

  fun readPayload(context: Context): WidgetPayload? {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val raw = prefs.getString(PAYLOAD_KEY, null)?.trim()
    if (raw.isNullOrEmpty()) return null
    return parseJson(raw)
  }

  fun activeCard(payload: WidgetPayload?): WidgetCardSnapshot? {
    if (payload == null || payload.cards.isEmpty()) return null
    val activeId = payload.activeCardId
    if (!activeId.isNullOrEmpty()) {
      payload.cards.firstOrNull { it.cardId == activeId }?.let { return it }
    }
    return payload.cards.firstOrNull()
  }

  fun cycleNextCard(context: Context): WidgetCardSnapshot? {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val raw = prefs.getString(PAYLOAD_KEY, null)?.trim() ?: return null
    val (nextCard, updatedJson) = cyclePayloadJson(raw) ?: return null
    if (updatedJson != raw) {
      prefs.edit().putString(PAYLOAD_KEY, updatedJson).apply()
    }
    return nextCard
  }

  internal fun nextCardIndex(payload: WidgetPayload): Int {
    if (payload.cards.isEmpty()) return -1
    if (payload.cards.size == 1) return 0
    val currentIndex = payload.cards.indexOfFirst { it.cardId == payload.activeCardId }
    return if (currentIndex >= 0) {
      (currentIndex + 1) % payload.cards.size
    } else {
      if (payload.cards.size > 1) 1 else 0
    }
  }

  internal fun nextCard(payload: WidgetPayload?): WidgetCardSnapshot? {
    if (payload == null || payload.cards.isEmpty()) return null
    val index = nextCardIndex(payload)
    return if (index in payload.cards.indices) payload.cards[index] else null
  }

  internal fun cyclePayloadJson(raw: String): Pair<WidgetCardSnapshot, String>? {
    val payload = parseJson(raw) ?: return null
    if (payload.cards.isEmpty()) return null
    if (payload.cards.size == 1) return payload.cards.first() to raw

    val nextIndex = nextCardIndex(payload)
    val nextCard = payload.cards[nextIndex]
    val updatedJson = try {
      val root = JSONObject(raw)
      root.put("activeCardId", nextCard.cardId)
      root.toString()
    } catch (_: Exception) {
      raw
    }
    return nextCard to updatedJson
  }

  fun clear(context: Context) {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    prefs.edit().remove(PAYLOAD_KEY).apply()
  }

  internal fun sanitizeJson(raw: String): String? {
    return try {
      val root = JSONObject(raw)
      val rawCards = root.optJSONArray("cards") ?: JSONArray()
      val cleanCards = JSONArray()
      for (i in 0 until rawCards.length()) {
        val obj = rawCards.optJSONObject(i) ?: continue
        val cardId = obj.optString("cardId", "").trim()
        val chainName = obj.optString("chainName", "").trim()
        if (cardId.isEmpty() || chainName.isEmpty()) continue
        val cleanObj = JSONObject()
        cleanObj.put("cardId", cardId)
        val sourceId = obj.optString("sourceId", "").trim()
        if (sourceId.isNotEmpty() && !sourceId.startsWith("manual:")) {
          cleanObj.put("sourceId", sourceId)
        }
        cleanObj.put("chainName", chainName)
        val candidateEan = obj.optString("staticEan13", "").trim()
        if (Ean13BitmapRenderer.isValidEan13(candidateEan)) {
          cleanObj.put("staticEan13", candidateEan)
        }
        cleanObj.put("isRotatingQr", obj.optBoolean("isRotatingQr", false))
        val deepLink = obj.optString("deepLinkUri", "").trim()
        cleanObj.put(
          "deepLinkUri",
          deepLink.ifEmpty { defaultDeepLink(cardId, sourceId.ifEmpty { null }) }
        )
        val cardUpdatedAt = obj.optString("updatedAt", "").trim()
        if (cardUpdatedAt.isNotEmpty()) {
          cleanObj.put("updatedAt", cardUpdatedAt)
        }
        cleanCards.put(cleanObj)
      }
      val out = JSONObject()
      out.put("schemaVersion", root.optInt("schemaVersion", 1))
      val activeId = root.optString("activeCardId", "").trim()
      if (activeId.isNotEmpty()) {
        out.put("activeCardId", activeId)
      }
      out.put("cards", cleanCards)
      val updatedAt = root.optString("updatedAt", "").trim()
      if (updatedAt.isNotEmpty()) {
        out.put("updatedAt", updatedAt)
      }
      out.toString()
    } catch (_: Exception) {
      null
    }
  }

  internal fun parseJson(raw: String): WidgetPayload? {
    return try {
      val root = JSONObject(raw)
      val schemaVersion = root.optInt("schemaVersion", 1)
      val activeCardId = root.optString("activeCardId", "").trim().ifEmpty { null }
      val rawCards = root.optJSONArray("cards") ?: return null
      val cards = mutableListOf<WidgetCardSnapshot>()
      for (i in 0 until rawCards.length()) {
        val obj = rawCards.optJSONObject(i) ?: continue
        val cardId = obj.optString("cardId", "").trim()
        val chainName = obj.optString("chainName", "").trim()
        if (cardId.isEmpty() || chainName.isEmpty()) continue
        val sourceId = obj.optString("sourceId", "").trim().ifEmpty { null }
        val candidateEan = obj.optString("staticEan13", "").trim()
        val staticEan13 = if (Ean13BitmapRenderer.isValidEan13(candidateEan)) {
          candidateEan
        } else {
          null
        }
        val isRotatingQr = obj.optBoolean("isRotatingQr", false)
        val rawDeepLink = obj.optString("deepLinkUri", "").trim()
        val deepLinkUri = rawDeepLink.ifEmpty { defaultDeepLink(cardId, sourceId) }
        cards.add(
          WidgetCardSnapshot(
            cardId = cardId,
            sourceId = sourceId,
            chainName = chainName,
            staticEan13 = staticEan13,
            isRotatingQr = isRotatingQr,
            deepLinkUri = deepLinkUri
          )
        )
      }
      WidgetPayload(
        schemaVersion = schemaVersion,
        activeCardId = activeCardId,
        cards = cards
      )
    } catch (_: Exception) {
      null
    }
  }

  private fun defaultDeepLink(cardId: String, sourceId: String?): String {
    if (!sourceId.isNullOrEmpty() && !sourceId.startsWith("manual:")) {
      return "foodsavr://cards?source=$sourceId"
    }
    return "foodsavr://cards?card=$cardId"
  }
}
