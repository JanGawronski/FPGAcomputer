"""Compare a captured HDMI picture with the text shown by rtl/terminal/terminal.vhd
or with the test picture of rtl/hdmi/test.vhd."""

import re
import subprocess
from pathlib import Path

FONT = Path(__file__).resolve().parent.parent / "rtl" / "terminal" / "chartable.mif"
WIDTH, HEIGHT = 1920, 1080
COLUMNS, ROWS = 240, 67
CHAR_WIDTH, CHAR_HEIGHT = 8, 16
MAX_DIFFERENCE = 0.02  # part of the lit pixels

# The capture card converts colours to YUV with a small error and changes pixels next to
# an edge. It doesn't change areas of one shade of grey.
MAX_COLOUR_DIFFERENCE = 2
MAX_EDGE_DIFFERENCE = 100
SKIPPED_FRAMES = 30  # a capture card needs some time to lock on the signal
NO_SIGNAL = 16  # brightness of the empty frame sent by the capture card, black from the board is 0


class NoSignal(Exception):
    """The capture card sends an empty frame. It sometimes misses the start of the
    signal, although a monitor connected to the board always shows the picture."""


def _font() -> list[list[bytes]]:
    """Rows of every character, one byte (0 or 1) per pixel."""
    pixels = bytearray(128 * CHAR_WIDTH * CHAR_HEIGHT)
    entry = r"^\s*(?:\[([0-9A-F]+)\.\.([0-9A-F]+)\]|([0-9A-F]+))\s*:\s*([01])\s*;"
    for first, last, single, value in re.findall(entry, FONT.read_text(), re.MULTILINE | re.IGNORECASE):
        start, end = (int(first, 16), int(last, 16)) if first else (int(single, 16),) * 2
        for address in range(start, end + 1):
            pixels[address] = int(value)
    size = CHAR_WIDTH * CHAR_HEIGHT
    return [
        [bytes(pixels[i : i + CHAR_WIDTH]) for i in range(char * size, (char + 1) * size, CHAR_WIDTH)]
        for char in range(128)
    ]


def text_memory(transcript: bytes) -> bytes:
    """Characters on the screen after the given output, as in terminal.vhd."""
    memory = bytearray(COLUMNS * ROWS)
    cursor = 0
    for char in transcript:
        if char == 0x0D:
            cursor = 0 if cursor >= 66 * COLUMNS else cursor // COLUMNS * COLUMNS
        elif char == 0x0A:
            cursor = cursor % COLUMNS if cursor >= 65 * COLUMNS else cursor + COLUMNS
        elif char != 0:
            memory[cursor] = char
            cursor = (cursor + 1) % len(memory)
    return bytes(memory)


def render(transcript: bytes) -> list[bytes]:
    font = _font()
    memory = text_memory(transcript)
    lines = []
    for row in range(ROWS):
        text = [font[char] if char < 128 else font[0x3F] for char in memory[row * COLUMNS :][:COLUMNS]]
        lines += [b"".join(glyph[y] for glyph in text) for y in range(CHAR_HEIGHT)]
    return lines + [bytes(WIDTH)] * (HEIGHT - len(lines))


def test_picture() -> bytes:
    """Red, green and blue of every pixel shown by rtl/hdmi/test.vhd."""
    white, black = b"\xff\xff\xff", b"\0\0\0"
    names = ["white", "yellow", "cyan", "green", "magenta", "red", "blue", "black"]
    channels = {"white": "rgb", "yellow": "rg", "cyan": "gb", "magenta": "rb", "black": ""}
    bars = b"".join(
        bytes(255 * (channel in channels.get(name, name[0])) for channel in "rgb") * (WIDTH // 8)
        for name in names
    )
    ramp = b"".join(bytes([level] * 3) * 8 for level in range(WIDTH // 8))
    checkerboard = [(white + black) * (WIDTH // 2), (black + white) * (WIDTH // 2)]
    part = HEIGHT // 3
    lines = [bars] * part + [ramp] * part + checkerboard * (part // 2)
    lines = [white + line[3:-3] + white for line in lines]
    lines[0] = lines[-1] = white * WIDTH
    return b"".join(lines)


def compare(picture: bytes, transcript: bytes) -> str | None:
    """Return the problem or None if a grayscale picture shows the expected text."""
    black_and_white = picture.translate(bytes(value >= 128 for value in range(256)))
    if not any(black_and_white):
        return "the picture is black"
    lit = different = 0
    for y, expected in enumerate(render(transcript)):
        actual = int.from_bytes(black_and_white[y * WIDTH : (y + 1) * WIDTH], "big")
        lit += expected.count(1)
        different += (actual ^ int.from_bytes(expected, "big")).bit_count()
    if different > MAX_DIFFERENCE * lit:
        return f"{different} pixels differ ({lit} should be lit)"
    return None


def _yuyv(line: bytes) -> bytes:
    """Convert a line from RGB like the capture card (BT.709, full range)."""
    pixels = []
    for red, green, blue in zip(line[::3], line[1::3], line[2::3]):
        y = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        pixels.append((y, (blue - y) / 1.8556 + 128, (red - y) / 1.5748 + 128))
    result = []
    for (y0, u0, v0), (y1, u1, v1) in zip(pixels[::2], pixels[1::2]):
        result += [y0, (u0 + u1) / 2, y1, (v0 + v1) / 2]
    return bytes(min(round(value), 255) for value in result)


def _allowed_differences(line: bytes) -> bytes:
    """Allowed difference of every byte of a line returned by _yuyv."""
    pairs = [line[i : i + 4] for i in range(0, len(line), 4)]
    result = b""
    for i, (y0, u, y1, v) in enumerate(pairs):
        near = pairs[max(i - 1, 0) : i + 2]
        components = [y for pair in near for y in pair[::2]], [pair[1] for pair in near], [pair[3] for pair in near]
        step = max(max(values) - min(values) for values in components)
        if step > 8:
            allowed = MAX_EDGE_DIFFERENCE
        else:
            allowed = step if u == v == 128 else MAX_COLOUR_DIFFERENCE
        result += bytes([allowed] * 4)
    return result


def compare_test_picture(frame: bytes) -> str | None:
    """Return the problem or None if a frame from capture() is the test picture."""
    picture = test_picture()
    correct = set()  # most lines are the same
    for y in range(HEIGHT):
        line = picture[3 * y * WIDTH : 3 * (y + 1) * WIDTH], frame[2 * y * WIDTH : 2 * (y + 1) * WIDTH]
        if line in correct:
            continue
        expected = _yuyv(line[0])
        for i, (a, b, allowed) in enumerate(zip(expected, line[1], _allowed_differences(expected))):
            if abs(a - b) > allowed:
                return f"wrong pixel in column {i // 2} of line {y} ({b} instead of {a})"
        correct.add(line)
    return None


def capture(device: str, screenshot: str | None = None) -> bytes:
    """Return a frame in the YUYV format."""
    size = f"{WIDTH}x{HEIGHT}"
    command = [
        "ffmpeg", "-loglevel", "error", "-f", "v4l2", "-input_format", "yuyv422",
        "-video_size", size, "-i", device,
        "-filter_complex", f"select=gte(n\\,{SKIPPED_FRAMES})[frame]", "-map", "[frame]",
        "-frames:v", "1", "-pix_fmt", "yuyv422", "-f", "rawvideo", "-",
    ]
    result = subprocess.run(command, capture_output=True, timeout=30)
    frame = result.stdout
    if len(frame) != 2 * WIDTH * HEIGHT:
        raise RuntimeError(f"no picture captured: {result.stderr.decode(errors='replace').strip()[-200:]}")
    if screenshot:
        subprocess.run(
            ["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "yuyv422",
             "-video_size", size, "-i", "-",
             "-vf", "scale=in_range=full:in_color_matrix=bt709,format=rgb24", screenshot],
            input=frame, check=True,
        )
    if frame[::2].count(NO_SIGNAL) == WIDTH * HEIGHT:
        raise NoSignal
    return frame


def check(device: str, transcript: bytes, screenshot: str | None = None) -> str | None:
    return compare(capture(device, screenshot)[::2], transcript)


def check_test_picture(device: str) -> str | None:
    return compare_test_picture(capture(device))
