package com.foodsavr.app.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LoyaltyWidgetStoreTest {

  private fun card(
    id: String,
    sourceId: String? = null,
    chainName: String = "Chain $id",
    staticEan13: String? = null,
    isRotatingQr: Boolean = false
  ) = WidgetCardSnapshot(
    cardId = id,
    sourceId = sourceId,
    chainName = chainName,
    staticEan13 = staticEan13,
    isRotatingQr = isRotatingQr,
    deepLinkUri = if (sourceId != null) "foodsavr://cards?source=$sourceId" else "foodsavr://cards?card=$id"
  )

  @Test
  fun sanitizeAndParseDropsInvalidEan13AndManualSourceIds() {
    val raw = """
      {
        "schemaVersion": 1,
        "activeCardId": "manual_1",
        "updatedAt": "2026-12-22T10:00:00Z",
        "cards": [
          {
            "cardId": "manual_1",
            "sourceId": "manual:manual_1",
            "chainName": "Coop",
            "staticEan13": "4006381333931",
            "isRotatingQr": false
          },
          {
            "cardId": "bff:rema",
            "sourceId": "rema",
            "chainName": "Rema 1000",
            "staticEan13": "SECRET_ROTATING_TOKEN",
            "isRotatingQr": true
          },
          {
            "cardId": "",
            "chainName": "Broken"
          }
        ]
      }
    """.trimIndent()

    val sanitized = LoyaltyWidgetStore.sanitizeJson(raw)
    assertNotNull(sanitized)
    sanitized!!
    assertFalse(sanitized.contains("SECRET_ROTATING_TOKEN"))
    assertFalse(sanitized.contains("manual:manual_1"))

    val payload = LoyaltyWidgetStore.parseJson(sanitized)
    assertNotNull(payload)
    payload!!
    assertEquals(1, payload.schemaVersion)
    assertEquals("manual_1", payload.activeCardId)
    assertEquals(2, payload.cards.size)

    val coop = payload.cards[0]
    assertEquals("manual_1", coop.cardId)
    assertNull(coop.sourceId)
    assertEquals("4006381333931", coop.staticEan13)
    assertFalse(coop.isRotatingQr)
    assertEquals("foodsavr://cards?card=manual_1", coop.deepLinkUri)

    val rema = payload.cards[1]
    assertEquals("bff:rema", rema.cardId)
    assertEquals("rema", rema.sourceId)
    assertNull(rema.staticEan13)
    assertTrue(rema.isRotatingQr)
    assertEquals("foodsavr://cards?source=rema", rema.deepLinkUri)
  }

  @Test
  fun parseAndSanitizeReturnNullForMalformedJson() {
    assertNull(LoyaltyWidgetStore.sanitizeJson("not-json"))
    assertNull(LoyaltyWidgetStore.parseJson("not-json"))
    assertNull(LoyaltyWidgetStore.parseJson("""{"schemaVersion": 1}"""))
  }

  @Test
  fun activeCardSelectsMatchingIdOrFallsBackToFirst() {
    assertNull(LoyaltyWidgetStore.activeCard(null))
    assertNull(LoyaltyWidgetStore.activeCard(WidgetPayload(1, "c1", emptyList())))

    val cards = listOf(card("c1"), card("c2"), card("c3"))
    assertEquals("c1", LoyaltyWidgetStore.activeCard(WidgetPayload(1, null, cards))?.cardId)
    assertEquals("c1", LoyaltyWidgetStore.activeCard(WidgetPayload(1, "missing", cards))?.cardId)
    assertEquals("c2", LoyaltyWidgetStore.activeCard(WidgetPayload(1, "c2", cards))?.cardId)
  }

  @Test
  fun cycleNextCardAdvancesFromIndex0To1WhenActiveCardIdIsNullOrUnrecognized() {
    val cards = listOf(card("c1"), card("c2"), card("c3"))

    // activeCardId == null -> activeCard() shows index 0 ("c1"), cycling advances to index 1 ("c2")
    val nullActive = WidgetPayload(1, null, cards)
    assertEquals(1, LoyaltyWidgetStore.nextCardIndex(nullActive))
    assertEquals("c2", LoyaltyWidgetStore.nextCard(nullActive)?.cardId)

    // activeCardId unrecognized -> activeCard() shows index 0 ("c1"), cycling advances to index 1 ("c2")
    val unknownActive = WidgetPayload(1, "unknown", cards)
    assertEquals(1, LoyaltyWidgetStore.nextCardIndex(unknownActive))
    assertEquals("c2", LoyaltyWidgetStore.nextCard(unknownActive)?.cardId)
  }

  @Test
  fun cycleNextCardWrapsAroundAndHandlesZeroOrOneCards() {
    val emptyPayload = WidgetPayload(1, null, emptyList())
    assertEquals(-1, LoyaltyWidgetStore.nextCardIndex(emptyPayload))
    assertNull(LoyaltyWidgetStore.nextCard(emptyPayload))
    assertNull(LoyaltyWidgetStore.cyclePayloadJson("""{"schemaVersion":1,"cards":[]}"""))

    val singleCard = listOf(card("c1"))
    val singlePayload = WidgetPayload(1, null, singleCard)
    assertEquals(0, LoyaltyWidgetStore.nextCardIndex(singlePayload))
    assertEquals("c1", LoyaltyWidgetStore.nextCard(singlePayload)?.cardId)

    val cards = listOf(card("c1"), card("c2"), card("c3"))
    assertEquals("c2", LoyaltyWidgetStore.nextCard(WidgetPayload(1, "c1", cards))?.cardId)
    assertEquals("c3", LoyaltyWidgetStore.nextCard(WidgetPayload(1, "c2", cards))?.cardId)
    assertEquals("c1", LoyaltyWidgetStore.nextCard(WidgetPayload(1, "c3", cards))?.cardId)
  }

  @Test
  fun cyclePayloadJsonPersistsNextActiveCardIdAcrossSequentialClicks() {
    val initialRaw = """
      {
        "schemaVersion": 1,
        "cards": [
          {"cardId": "c1", "chainName": "Rema 1000"},
          {"cardId": "c2", "chainName": "Coop"},
          {"cardId": "c3", "chainName": "Trumf"}
        ]
      }
    """.trimIndent()

    // First click with activeCardId omitted -> advances from c1 (index 0) to c2 (index 1)
    val step1 = LoyaltyWidgetStore.cyclePayloadJson(initialRaw)!!
    assertEquals("c2", step1.first.cardId)
    assertEquals("c2", LoyaltyWidgetStore.parseJson(step1.second)?.activeCardId)

    // Second click -> c3
    val step2 = LoyaltyWidgetStore.cyclePayloadJson(step1.second)!!
    assertEquals("c3", step2.first.cardId)
    assertEquals("c3", LoyaltyWidgetStore.parseJson(step2.second)?.activeCardId)

    // Third click -> wraps to c1
    val step3 = LoyaltyWidgetStore.cyclePayloadJson(step2.second)!!
    assertEquals("c1", step3.first.cardId)
    assertEquals("c1", LoyaltyWidgetStore.parseJson(step3.second)?.activeCardId)
  }
}
