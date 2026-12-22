package com.foodsavr.app.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class Ean13BitmapRendererTest {

  @Test
  fun validatesKnownGoodEan13Barcodes() {
    assertTrue(Ean13BitmapRenderer.isValidEan13("4006381333931"))
    assertTrue(Ean13BitmapRenderer.isValidEan13("7038010000010"))
    assertTrue(Ean13BitmapRenderer.isValidEan13("5901234123457"))
    assertTrue(Ean13BitmapRenderer.isValidEan13("0012345678905"))
  }

  @Test
  fun rejectsInvalidCheckDigitsLengthsAndNonDigits() {
    assertFalse(Ean13BitmapRenderer.isValidEan13("7038010000018"))
    assertFalse(Ean13BitmapRenderer.isValidEan13("4006381333932"))
    assertFalse(Ean13BitmapRenderer.isValidEan13("400638133393"))
    assertFalse(Ean13BitmapRenderer.isValidEan13("40063813339310"))
    assertFalse(Ean13BitmapRenderer.isValidEan13("400638133393a"))
    assertFalse(Ean13BitmapRenderer.isValidEan13("400638 333931"))
    assertFalse(Ean13BitmapRenderer.isValidEan13(""))
  }

  @Test
  fun computesModulo10CheckDigitAndValidates12DigitPrefix() {
    assertEquals(1, Ean13BitmapRenderer.computeCheckDigit("400638133393"))
    assertEquals(0, Ean13BitmapRenderer.computeCheckDigit("703801000001"))
    assertEquals(7, Ean13BitmapRenderer.computeCheckDigit("590123412345"))
    assertEquals(5, Ean13BitmapRenderer.computeCheckDigit("001234567890"))

    assertThrows(IllegalArgumentException::class.java) {
      Ean13BitmapRenderer.computeCheckDigit("40063813339")
    }
    assertThrows(IllegalArgumentException::class.java) {
      Ean13BitmapRenderer.computeCheckDigit("4006381333931")
    }
    assertThrows(IllegalArgumentException::class.java) {
      Ean13BitmapRenderer.computeCheckDigit("40063813339a")
    }
  }

  @Test
  fun encodes95ModulesWithGuardsAndIso15420Parity() {
    val modules = Ean13BitmapRenderer.encodeModules("4006381333931")
    assertNotNull(modules)
    modules!!
    assertEquals(95, modules.size)

    // Start guard: 101
    assertEquals(listOf(true, false, true), modules.slice(0..2))
    // Center guard: 01010
    assertEquals(listOf(false, true, false, true, false), modules.slice(45..49))
    // End guard: 101
    assertEquals(listOf(true, false, true), modules.slice(92..94))

    // Exact ISO/IEC 15420 bar string for 4006381333931 (first digit 4 => LGLLGG).
    val expected =
      "101" + // start
        "0001101" + // 0 L
        "0100111" + // 0 G
        "0101111" + // 6 L
        "0111101" + // 3 L
        "0001001" + // 8 G
        "0110011" + // 1 G
        "01010" + // center
        "1000010" + // 3 R
        "1000010" + // 3 R
        "1000010" + // 3 R
        "1110100" + // 9 R
        "1000010" + // 3 R
        "1100110" + // 1 R
        "101" // end
    val actual = modules.joinToString(separator = "") { if (it) "1" else "0" }
    assertEquals(expected, actual)

    // First digit 0 => LLLLLL (all L-parity on left half, odd number of 1s per digit)
    val zeroModules = Ean13BitmapRenderer.encodeModules("0012345678905")!!
    assertEquals(95, zeroModules.size)
    // Left half digits (indices 3..44): each 7-module L-code has odd weight (3 or 5)
    for (digitIdx in 0 until 6) {
      val start = 3 + digitIdx * 7
      val ones = zeroModules.slice(start until start + 7).count { it }
      assertEquals(1, ones % 2)
    }
    // Right half digits (indices 50..91): each 7-module R-code has even weight (2 or 4)
    for (digitIdx in 0 until 6) {
      val start = 50 + digitIdx * 7
      val ones = zeroModules.slice(start until start + 7).count { it }
      assertEquals(0, ones % 2)
    }
  }

  @Test
  fun encodeModulesReturnsNullForInvalidInputs() {
    assertNull(Ean13BitmapRenderer.encodeModules("7038010000018"))
    assertNull(Ean13BitmapRenderer.encodeModules("not-a-barcode"))
    assertNull(Ean13BitmapRenderer.encodeModules(""))
  }
}
