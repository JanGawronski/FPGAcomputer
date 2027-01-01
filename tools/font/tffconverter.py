"""Convert the unscii-16 font to the memory of the terminal.

    python3 tools/font/tffconverter.py

unscii-16 is a public domain font by Viznut: http://viznut.fi/unscii/
Every line of the .hex file is code:bitmap, both hexadecimal. A bitmap of a character
with 8x16 pixels has 16 bytes, one for each row, and the highest bit is on the left.
"""

from pathlib import Path

FOLDER = Path(__file__).resolve().parent
FONT = FOLDER / "unscii-16.hex"
OUTPUT = FOLDER.parent.parent / "rtl" / "terminal" / "chartable.mif"

CELL_W = 8
CELL_H = 16
START = 32
END = 126           # inclusive, other characters are empty

# address = char_code * CELL_H * CELL_W + row * CELL_W + column, one pixel in each word
mem = [0] * (128 * CELL_H * CELL_W)

for line in FONT.read_text(encoding="ascii").splitlines():
    code, bitmap = line.split(":")
    code = int(code, 16)
    if START <= code <= END:
        assert len(bitmap) * 4 == CELL_W * CELL_H, f"wrong size of {chr(code)!r}"
        pixels = f"{int(bitmap, 16):0{CELL_W * CELL_H}b}"
        address = code * CELL_W * CELL_H
        mem[address : address + CELL_W * CELL_H] = map(int, pixels)

lines = [f"DEPTH = {len(mem)};", "WIDTH = 1;", "ADDRESS_RADIX = HEX;", "DATA_RADIX = BIN;", "CONTENT", "BEGIN"]
lines += [f"  {address:04X} : {pixel};" for address, pixel in enumerate(mem)]
lines += ["END;", ""]

OUTPUT.write_text("\n".join(lines), encoding="utf-8")
print(f"Wrote {OUTPUT}")
