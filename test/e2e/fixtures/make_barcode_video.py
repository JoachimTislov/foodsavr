#!/usr/bin/env python3
"""Writes a short .y4m clip of a large EAN-13 barcode for Chromium's fake camera.

Usage: make_barcode_video.py OUTPUT.y4m [EAN13_DIGITS]

Pure standard library, so CI needs neither Pillow nor ffmpeg. The clip is
640x480, black bars on white with wide quiet zones, a few frames long;
Chromium loops it.
"""
import sys

WIDTH, HEIGHT, FPS, FRAMES = 640, 480, 5, 10
L = ["0001101", "0011001", "0010011", "0111101", "0100011",
     "0110001", "0101111", "0111011", "0110111", "0001011"]
G = ["0100111", "0110011", "0011011", "0100001", "0011101",
     "0111001", "0000101", "0010001", "0001001", "0010111"]
R = ["1110010", "1100110", "1101100", "1000010", "1011100",
     "1001110", "1010000", "1000100", "1001000", "1110100"]
PARITY = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG",
          "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]


def check_digit(first12: str) -> int:
    total = sum(int(d) * (3 if i % 2 else 1) for i, d in enumerate(first12))
    return (10 - total % 10) % 10


def modules(code: str) -> str:
    if len(code) != 13 or not code.isdigit() or int(code[12]) != check_digit(code[:12]):
        raise SystemExit(f"{code} is not a valid EAN-13")
    parity = PARITY[int(code[0])]
    left = "".join((L if p == "L" else G)[int(d)] for p, d in zip(parity, code[1:7]))
    right = "".join(R[int(d)] for d in code[7:])
    return "101" + left + "01010" + right + "101"


def frame(code: str) -> bytes:
    bars = modules(code)
    quiet = 9
    unit = (WIDTH - 40) // (len(bars) + 2 * quiet)
    total = unit * (len(bars) + 2 * quiet)
    left_pad = (WIDTH - total) // 2
    row = bytearray([255] * WIDTH)
    for i, bit in enumerate(bars):
        if bit == "1":
            start = left_pad + (quiet + i) * unit
            row[start:start + unit] = bytes(unit)
    top, bottom = HEIGHT // 6, HEIGHT * 5 // 6
    y = bytearray()
    for r in range(HEIGHT):
        y += row if top <= r < bottom else bytes([255] * WIDTH)
    chroma = bytes([128]) * (WIDTH * HEIGHT // 4)
    return bytes(y) + chroma + chroma


def main() -> None:
    out = sys.argv[1]
    code = sys.argv[2] if len(sys.argv) > 2 else "7038010009457"
    data = frame(code)
    with open(out, "wb") as f:
        f.write(f"YUV4MPEG2 W{WIDTH} H{HEIGHT} F{FPS}:1 Ip A1:1 C420jpeg\n".encode())
        for _ in range(FRAMES):
            f.write(b"FRAME\n" + data)


if __name__ == "__main__":
    main()
