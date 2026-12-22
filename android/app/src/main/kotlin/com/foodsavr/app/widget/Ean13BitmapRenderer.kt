package com.foodsavr.app.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import kotlin.math.max

/**
 * Pure-Kotlin ISO/IEC 15420 EAN-13 validator, encoder, and high-contrast
 * black-on-white [Bitmap] renderer for offline home-screen widgets.
 */
object Ean13BitmapRenderer {
  private val firstDigitParity = arrayOf(
    "LLLLLL", // 0
    "LLGLGG", // 1
    "LLGGLG", // 2
    "LLGGGL", // 3
    "LGLLGG", // 4
    "LGGLLG", // 5
    "LGGGLL", // 6
    "LGLGLG", // 7
    "LGLGGL", // 8
    "LGGLGL"  // 9
  )

  private val lCodes = arrayOf(
    "0001101", // 0
    "0011001", // 1
    "0010011", // 2
    "0111101", // 3
    "0100011", // 4
    "0110001", // 5
    "0101111", // 6
    "0111011", // 7
    "0110111", // 8
    "0001011"  // 9
  )

  private val gCodes = arrayOf(
    "0100111", // 0
    "0110011", // 1
    "0011011", // 2
    "0100001", // 3
    "0011101", // 4
    "0111001", // 5
    "0000101", // 6
    "0010001", // 7
    "0001001", // 8
    "0010111"  // 9
  )

  private val rCodes = arrayOf(
    "1110010", // 0
    "1100110", // 1
    "1101100", // 2
    "1000010", // 3
    "1011100", // 4
    "1001110", // 5
    "1010000", // 6
    "1000100", // 7
    "1001000", // 8
    "1110100"  // 9
  )

  private const val START_END_GUARD = "101"
  private const val CENTER_GUARD = "01010"
  private val GUARD_INDICES = setOf(0, 2, 46, 48, 92, 94)

  const val LEFT_QUIET_MODULES = 11
  const val RIGHT_QUIET_MODULES = 7
  const val BAR_MODULES = 95
  const val TOTAL_MODULES = LEFT_QUIET_MODULES + BAR_MODULES + RIGHT_QUIET_MODULES // 113

  fun isValidEan13(input: String): Boolean {
    if (input.length != 13) return false
    for (ch in input) {
      if (ch !in '0'..'9') return false
    }
    val expected = computeCheckDigit(input.substring(0, 12))
    return (input[12] - '0') == expected
  }

  fun computeCheckDigit(first12Digits: String): Int {
    require(first12Digits.length == 12 && first12Digits.all { it in '0'..'9' }) {
      "Must be exactly 12 ASCII digits"
    }
    var sum = 0
    for (i in 0 until 12) {
      val digit = first12Digits[i] - '0'
      sum += if (i % 2 == 0) digit else digit * 3
    }
    return (10 - (sum % 10)) % 10
  }

  fun encodeModules(digits: String): BooleanArray? {
    if (!isValidEan13(digits)) return null
    val firstDigit = digits[0] - '0'
    val parity = firstDigitParity[firstDigit]
    val modules = BooleanArray(BAR_MODULES)
    var cursor = 0

    fun appendPattern(pattern: String) {
      for (ch in pattern) {
        modules[cursor++] = (ch == '1')
      }
    }

    appendPattern(START_END_GUARD)
    for (i in 0 until 6) {
      val digit = digits[1 + i] - '0'
      appendPattern(if (parity[i] == 'L') lCodes[digit] else gCodes[digit])
    }
    appendPattern(CENTER_GUARD)
    for (i in 0 until 6) {
      val digit = digits[7 + i] - '0'
      appendPattern(rCodes[digit])
    }
    appendPattern(START_END_GUARD)
    return modules
  }

  fun renderBitmap(
    digits: String,
    targetWidthPx: Int = 678,
    targetHeightPx: Int = 180
  ): Bitmap? {
    val modules = encodeModules(digits) ?: return null
    val safeWidth = max(TOTAL_MODULES, targetWidthPx)
    val safeHeight = max(48, targetHeightPx)
    val moduleWidth = max(1, safeWidth / TOTAL_MODULES)
    val contentWidth = moduleWidth * TOTAL_MODULES
    val originX = (safeWidth - contentWidth) / 2

    val bitmap = Bitmap.createBitmap(safeWidth, safeHeight, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    canvas.drawColor(Color.WHITE)

    val paint = Paint().apply {
      color = Color.BLACK
      style = Paint.Style.FILL
      isAntiAlias = false
    }

    val topPadding = max(4, (safeHeight * 0.05f).toInt())
    val bottomPadding = max(4, (safeHeight * 0.05f).toInt())
    val guardBottom = (safeHeight - bottomPadding).toFloat()
    val guardDrop = max(4f, safeHeight * 0.08f)
    val dataBottom = max((topPadding + 8).toFloat(), guardBottom - guardDrop)

    var i = 0
    while (i < modules.size) {
      if (!modules[i]) {
        i++
        continue
      }
      val isGuard = GUARD_INDICES.contains(i)
      var end = i + 1
      while (end < modules.size && modules[end] && GUARD_INDICES.contains(end) == isGuard) {
        end++
      }
      val left = (originX + (LEFT_QUIET_MODULES + i) * moduleWidth).toFloat()
      val right = (originX + (LEFT_QUIET_MODULES + end) * moduleWidth).toFloat()
      val bottom = if (isGuard) guardBottom else dataBottom
      canvas.drawRect(left, topPadding.toFloat(), right, bottom, paint)
      i = end
    }

    return bitmap
  }
}
