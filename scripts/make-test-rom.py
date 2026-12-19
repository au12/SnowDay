#!/usr/bin/env python3
"""Writes Snow Day's own tiny NES test program: a blue screen that puts one byte in battery RAM.

It is written here, byte by byte, so tests and CI have something to run without any game in the repository.
The same program is in Packages/RetroKit/Tests/RetroKitTests/CoreHostTests.swift.

    scripts/make-test-rom.py out.nes
"""
import sys

code = [
    0x78, 0xD8, 0xA2, 0xFF, 0x9A,              # SEI, CLD, LDX #$FF, TXS
    0x2C, 0x02, 0x20,                          # BIT $2002
    0x2C, 0x02, 0x20, 0x10, 0xFB,              # wait for vblank
    0x2C, 0x02, 0x20, 0x10, 0xFB,              # and again
    0xA9, 0x3F, 0x8D, 0x06, 0x20,              # PPU address $3F00
    0xA9, 0x00, 0x8D, 0x06, 0x20,
    0xA9, 0x21, 0x8D, 0x07, 0x20,              # backdrop colour $21
    0xA9, 0x00, 0x8D, 0x06, 0x20, 0x8D, 0x06, 0x20,
    0xA9, 0x5A, 0x8D, 0x00, 0x60,              # battery RAM $6000 = $5A
]
loop = 0xC000 + len(code)
code += [0x4C, loop & 0xFF, loop >> 8]         # JMP to itself
prg = [0xEA] * 16384
prg[:len(code)] = code
prg[0x3FFA], prg[0x3FFB] = loop & 0xFF, loop >> 8
prg[0x3FFC], prg[0x3FFD] = 0x00, 0xC0
prg[0x3FFE], prg[0x3FFF] = loop & 0xFF, loop >> 8
header = [0x4E, 0x45, 0x53, 0x1A, 1, 0, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0]
with open(sys.argv[1], "wb") as out:
    out.write(bytes(header + prg))
