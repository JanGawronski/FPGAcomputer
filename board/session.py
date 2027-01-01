"""Shell commands of the board test and the checks of their output.

sim/test_system.py runs the same session on the simulated computer.
"""

import random
import re
from pathlib import Path

from tools import assembler, filesystem

ROOT = Path(__file__).resolve().parent.parent
MASK = 0xFFFF_FFFF
NOT_FOUND = 0x1000_0001
WORDS = filesystem.BLOCK_SIZE // 4
HELLO = "Hello World!\r\n"

# Every word of the file _cnX is a fixed random number plus the number that
# increment.asm has added so far. The state of the card does not have to be known
# before a test, but a file that was not written correctly is always noticed.
DATA = [
    [random.Random(f"{index} {word}").getrandbits(32) for word in range(WORDS)]
    for index in range(3)
]
INCREMENTS = (1, 3, 5)

ALU_PAIRS = [
    (7, 5), (0xFFFFFFEB, 5), (5, 0xFFFFFFEB), (0xFFFFFFFF, 0xFFFFFFFF),
    (0x80000000, 0x80000000), (0x7FFFFFFF, 31), (0x12345678, 0x9ABCDEF0), (0, 0xDEADBEEF),
]

COMMANDS = [
    "exec _hel", "exec _non",
    "exec _rem", "exec _lst",
    "exec _alu", "exec _dmp",
    "exec _sum", "exec _dmp", "exec _inc", "exec _sum", "exec _dmp",
    "exec _cpy", "exec _suc", "exec _dmp", "exec _lst",
    "exec _rem", "exec _dmp", "exec _lst",
    "asm _src _obj", "exec _obj", "asm _bad _obj",
    "exec _ram", "exec _dmp", "exec _hel",
]


def _assemble(source: str) -> bytes:
    return assembler.to_bytes(assembler.assemble(source))


def _rename(source: str, old: str, new: str) -> str:
    """Change the beginning of filenames, which are hexadecimal numbers in programs."""
    old, new = (f"0x{name.encode('ascii').hex().upper()}" for name in (old, new))
    if old not in source:
        raise ValueError(f"{old} is not in the program")
    return source.replace(old, new)


def files() -> dict[str, bytes]:
    """Files that have to be on the SD card. All names start with '_'."""
    programs = ROOT / "programs"
    tests = programs / "tests"
    copy = _rename(_rename((tests / "copy.asm").read_text(), "src", "_cn"), "dst", "_cp")
    result = {
        "_hel": _assemble((programs / "helo.asm").read_text()),
        "_lst": _assemble((programs / "list.asm").read_text()),
        "_dmp": _assemble((tests / "dump.asm").read_text()),
        "_sum": _assemble((tests / "sum.asm").read_text()),
        "_suc": _assemble(_rename((tests / "sum.asm").read_text(), "_cn", "_cp")),
        "_inc": _assemble((tests / "increment.asm").read_text()),
        "_cpy": _assemble(copy),
        "_rem": _assemble((tests / "cleanup.asm").read_text()),
        "_alu": _assemble(_rename((tests / "alu.asm").read_text(), "out0", "_non")),
        "_ram": _assemble((tests / "ram.asm").read_text()),
        "_src": (programs / "helo.asm").read_bytes(),
        "_bad": (programs / "bsrc.asm").read_bytes(),
    }
    for index, data in enumerate(DATA):
        result[f"_cn{index}"] = b"".join(word.to_bytes(4, "big") for word in data)
    return result


def alu_results() -> list[int]:
    """Expected results of programs/tests/alu.asm."""
    expected = []
    for a, b in ALU_PAIRS:
        signed_a = a - (a >> 31 << 32)
        signed_b = b - (b >> 31 << 32)
        shift = b & 31
        expected += [
            a + b, a - b, a ^ b, a | b, a & b, a << shift, a >> shift, signed_a >> shift,
            int(signed_a < signed_b), int(a < b),
        ]
        higher = signed_a * b >> 32 & MASK
        lower = higher * b & MASK
        expected += [a * b, signed_a * signed_b >> 32, a * b >> 32, higher, lower, lower * lower >> 32]
    return [value & MASK for value in expected]


def _numbers(output: str) -> list[int]:
    """Output of dump.asm: one hexadecimal word per line."""
    lines = output.split("\r\n")
    if lines.pop() != "" or not all(re.fullmatch("[0-9a-f]{8}", line) for line in lines):
        raise ValueError(f"unexpected output {output[:80]!r}")
    return [int(line, 16) for line in lines]


def _expected_sums(added: list[int]) -> list[int]:
    result = []
    for data, number in zip(DATA, added):
        checksum = 0
        for word in data:
            checksum = ((checksum << 5 | checksum >> 27) + word + number) & MASK
        result += [assembler.PROGRAM_ADDRESS, (data[0] + number) & MASK, checksum]
    return result


def _equal(actual, expected) -> str | None:
    if actual == expected:
        return None
    if isinstance(expected, list) and len(actual) == len(expected):
        wrong = [i for i, (a, e) in enumerate(zip(actual, expected)) if a != e]
        i = wrong[0]
        return f"{len(wrong)} wrong words, first at {i}: {actual[i]:08x} instead of {expected[i]:08x}"
    return f"got {str(actual)[:120]!r}, expected {str(expected)[:120]!r}"


def _listed(output: str) -> set[str]:
    return set(re.findall(r"^(_\S{3}) \d+\r$", output, re.MULTILINE))


def check(outputs: list[str]) -> list[tuple[str, str | None]]:
    """Return (test name, problem) pairs. The problem is None if the test passed.

    outputs holds the output of COMMANDS, and is shorter if the computer hung.
    """
    created = {"_cp0", "_cp1", "_cp2"}
    permanent = set(files())

    def sums(index: int) -> list[int]:
        """How much has been added to each file, if the files are consistent."""
        numbers = _numbers(outputs[index])
        added = [(first - data[0]) & MASK for first, data in zip(numbers[1::3], DATA)]
        problem = _equal(numbers, _expected_sums(added))
        if problem:
            raise ValueError(f"damaged file: {problem}")
        return added

    def files_written():
        before, after = sums(7), sums(10)
        return _equal(after, [(old + n) & MASK for old, n in zip(before, INCREMENTS)])

    def files_copied():
        return _equal(sums(13), sums(10)) or _equal(_listed(outputs[14]), permanent | created)

    def files_removed():
        return _equal(_numbers(outputs[16]), [0, 0, 0, NOT_FOUND, NOT_FOUND]) or _equal(
            _listed(outputs[17]), permanent
        )

    def program_assembled():
        return _equal(outputs[18:20], ["Assembled: _obj\r\n", HELLO])

    tests = [
        ("program prints text", 0, lambda: _equal(outputs[0], HELLO)),
        ("unknown file is reported", 1, lambda: _equal(outputs[1], "Not found: _non\r\n")),
        ("files are listed", 3, lambda: _equal(_listed(outputs[3]), permanent)),
        ("arithmetic prints nothing", 4, lambda: _equal(outputs[4], "")),
        ("arithmetic results", 5, lambda: _equal(_numbers(outputs[5]), alu_results())),
        ("three files are read and written", 10, files_written),
        ("three files are created and copied", 14, files_copied),
        ("files are removed", 17, files_removed),
    ]
    if len(outputs) > 18 and not outputs[18].startswith("Not found: asm"):
        tests += [
            ("source is assembled and runs", 19, program_assembled),
            ("error in source is reported", 20, lambda: _equal(outputs[20], "Error line 003\r\n")),
        ]
    tests += [
        ("upper address bits are ignored", 22, lambda: _equal(_numbers(outputs[22]), [0x1234, 0x5678, 0x1234, 0x5678])),
        ("computer still works", 23, lambda: _equal(outputs[23], HELLO)),
    ]

    results = []
    for name, last_command, test in tests:
        if last_command >= len(outputs):
            problem = f'the computer stopped responding at "{COMMANDS[len(outputs)]}"'
        else:
            try:
                problem = test()
            except ValueError as error:
                problem = str(error)
        results.append((name, problem))
    return results
