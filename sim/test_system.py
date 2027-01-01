"""System tests: run programs on the simulated computer (requires NVC).

Run from the repository root, several tests at a time:
    python3 -m sim.test_system
or one test in this process:
    python3 -m unittest sim.test_system.SystemTests.test_two_removes
"""

import os
import random
import re
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

from board import card, screen, session
from sim import cpu_model
from tools import assembler, filesystem

ROOT = Path(__file__).resolve().parent.parent
SIM = ROOT / "sim"
PROGRAMS = ROOT / "programs"
CARD_SECTORS = 65  # metadata and 64 files
PARALLEL_TESTS = os.cpu_count() or 1

NOT_FOUND = 0x10000001


_build_directory = tempfile.TemporaryDirectory(prefix="fpga-sim-")
BUILD = Path(_build_directory.name)


def _nvc(library: str, *args: str) -> subprocess.CompletedProcess:
    command = ["nvc", "--std=2008", "-L", ".", f"--work={library}", "--ieee-warnings=off-at-0"]
    return subprocess.run([*command, *args], cwd=BUILD, text=True, capture_output=True)


def _sources() -> list[Path]:
    project = (ROOT / "quartus" / "computer.qsf").read_text()
    sources = []
    for name in re.findall(r"VHDL_FILE \.\./(\S+)", project):
        sources.append(ROOT / name)
    return sources


def setUpModule() -> None:
    # Entities have to be compiled before the entities that use them.
    sources = _sources()
    sources.sort(key=lambda path: path.name == "system_top.vhd")
    steps = [
        ("pll", [SIM / "stubs" / "pll.vhd"]),
        ("work", [SIM / "stubs" / "agilex_reset_release.vhd", SIM / "sd_card_model.vhd",
                  *sources, SIM / "system_tb.vhd", SIM / "arbiter_tb.vhd",
                  SIM / "video_tb.vhd", SIM / "i2c_tb.vhd"]),
    ]
    for library, files in steps:
        result = _nvc(library, "-a", *map(str, files))
        if result.returncode != 0:
            raise RuntimeError(result.stdout + result.stderr)


def assemble(path: Path) -> bytes:
    return assembler.to_bytes(assembler.assemble(path.read_text()))


def program(name: str) -> bytes:
    return assemble(PROGRAMS / f"{name}.asm")


def words(data: bytes) -> list[int]:
    return [int.from_bytes(data[i : i + 4], "big") for i in range(0, len(data), 4)]


def pack(values: list[int]) -> bytes:
    return b"".join(value.to_bytes(4, "big") for value in values)


def random_source(generator: random.Random) -> bytes:
    """Random program that fits in one sector and uses every instruction."""

    def register() -> str:
        return generator.choice("Rr") + str(generator.randrange(256))

    def number(low: int, high: int) -> str:
        value = generator.choice([low, high, 0, generator.randint(low, high)])
        text = generator.choice(["{:d}", "0x{:x}", "0X{:08X}"]).format(abs(value))
        return "-" + text if value < 0 else text

    formats = {"HALT": "", "LLO": "rh", "LHI": "rh", "LI": "ri", "WORD": "i", "LOAD": "rr", "STORE": "rr"}
    formats |= {name: "r" for name in assembler.OS_OPS}
    formats |= {name: "rrr" for name in [*assembler.ALU_OPS, *assembler.JUMP_OPS]}

    source = ""
    while True:
        name = generator.choice(list(formats))
        operands = []
        for kind in formats[name]:
            if kind == "r":
                operands.append(register())
            elif kind == "h":
                operands.append(number(0, 0xFFFF))
            else:
                operands.append(number(-(1 << 31), 0xFFFFFFFF))
        if name == "HALT" and generator.random() < 0.5:
            operands = []
        separator = generator.choice([",", ", ", " ,\t"])
        line = generator.choice(["", "  ", "\t"]) + generator.choice([name, name.lower(), name.title()])
        line += generator.choice([" ", "   ", "\t"]) + separator.join(operands)
        line += generator.choice(["", "", " ", "; text, R1: 5", " # 'text'"])
        line += generator.choice(["\n", "\n", "\r\n", "\n\n", "\n; comment\n"])
        if len(source) + len(line) > filesystem.BLOCK_SIZE:
            # Fill the whole sector sometimes, so that it has no terminating zero.
            if generator.random() < 0.5:
                source += ";" * (filesystem.BLOCK_SIZE - len(source))
            return source.encode("ascii")
        source += line


def random_calculations(generator: random.Random) -> str:
    """Random program of register and RAM instructions. HALT returns a checksum of the registers."""
    used = [1, 2, 3, 4, 5, 6, 33, 64, 255]

    def register() -> str:
        return f"R{generator.choice(used)}"

    lines = [f"LI R{i}, {generator.choice([generator.getrandbits(32), 1 << 31, (1 << 32) - 1, generator.getrandbits(5)])}"
             for i in (1, 2, 3, 33)]
    for _ in range(48):
        kind = generator.random()
        if kind < 0.85:
            lines.append(f"{generator.choice(list(assembler.ALU_OPS))} {register()}, {register()}, {register()}")
        elif kind < 0.93:
            lines.append(f"LI {register()}, {generator.getrandbits(32)}")
        else:
            lines += [f"LI R40, {generator.randrange(5000, 5100)}", f"STORE {register()}, R40", f"LOAD {register()}, R40"]
    lines.append("LI R41, 0x9E3779B1")
    for i in [*used, 50]:
        lines += [f"XOR R20, R20, R{i}", "MULHU R21, R20, R41", "MUL R20, R20, R41", "XOR R20, R20, R21"]
    return "\n".join([*lines, "HALT R20"])


class SystemTests(unittest.TestCase):
    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)
        self.card = str(self.directory / "card.img")
        block_device = patch.object(filesystem, "_require_block_device")
        block_device.start()
        self.addCleanup(block_device.stop)

    def run_computer(
        self, commands: list[str], files: dict[str, bytes], timeout_ms: int = 40, faulty_card: bool = False
    ) -> None:
        """Type commands into the shell of a freshly started computer."""
        Path(self.card).write_bytes(bytes(CARD_SECTORS * filesystem.BLOCK_SIZE))
        filesystem.init(self.card)
        for name, data in files.items():
            filesystem.create_file(self.card, name)
            filesystem.write_file(self.card, name, data)

        image_in = self.directory / "in.hex"
        image_out = self.directory / "out.hex"
        uart_out = self.directory / "uart.txt"
        report = self.directory / "report.txt"
        image = Path(self.card).read_bytes()
        image_in.write_text("".join(f"{word:08X}\n" for word in words(image)))

        result = _nvc(
            "work", "-e", "--jit", "--no-save", "system_tb",
            f"-gG_COMMANDS={';'.join(commands)}",
            f"-gG_IMAGE_IN={image_in}", f"-gG_IMAGE_OUT={image_out}",
            f"-gG_FAULTY_CARD={str(faulty_card).lower()}",
            f"-gG_TIMEOUT_MS={timeout_ms}", f"-gG_UART_OUT={uart_out}", f"-gG_REPORT_OUT={report}",
            "-r",
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        Path(self.card).write_bytes(
            b"".join(bytes.fromhex(line) for line in image_out.read_text().split())
        )
        self.uart = uart_out.read_bytes().decode("latin-1")
        *self.report, self.leds = report.read_text().splitlines()
        self.assertNotIn("timeout", self.report, "the computer stopped responding")
        self.assertNotIn("start timeout", self.report, "the computer did not start")
        self.results = [
            None if line == "none" else int(line.split()[0], 16) for line in self.report
        ]

    def assertFile(self, name: str, expected: bytes) -> None:
        actual = filesystem.read_file(self.card, name)
        expected = expected.ljust(filesystem.BLOCK_SIZE, b"\0")
        self.assertEqual(words(actual), words(expected), f"wrong content of {name}")

    def test_hello_program_and_unknown_file(self):
        self.run_computer(["exec helo", "exec nope"], {"helo": program("helo")})
        self.assertEqual(
            self.uart, "exec helo\r\nHello World!\r\nexec nope\r\nNot found: nope\r\n"
        )
        self.assertEqual(self.results, [0, None])

    def test_hdmi_test_command(self):
        self.run_computer(["hdmi test", "exec helo"], {"helo": program("helo")})
        self.assertEqual(self.uart, "hdmi test\r\nexec helo\r\nHello World!\r\n")
        self.assertEqual(self.leds, "0101")

    def test_hdmi_terminal_command(self):
        commands = ["hdmi test", "hdmi terminal", "hdmi terminal", "exec helo"]
        self.run_computer(commands, {"helo": program("helo")})
        self.assertEqual(self.uart, "\r\n".join(commands) + "\r\nHello World!\r\n")
        self.assertEqual(self.leds, "1001")

    def test_card_with_wrong_and_missing_answers(self):
        self.run_computer(["exec test"], {"test": program("add")}, faulty_card=True)
        self.assertEqual(self.results, [42])

    def test_program_result(self):
        self.run_computer(["exec test"], {"test": program("add")})
        self.assertEqual(self.results, [42])

    def test_list_program(self):
        self.run_computer(["exec list"], {"list": program("list"), "abcd": b"", "in00": b""})
        self.assertEqual(self.uart, "exec list\r\nlist 1\r\nabcd 2\r\nin00 3\r\n")

    def test_two_writes_store_two_different_files(self):
        self.run_computer(["exec test"], {"test": program("tests/write"), "aaaa": b"", "bbbb": b""})
        self.assertFile("aaaa", pack([0xA0000000 + i for i in range(128)]))
        self.assertFile("bbbb", pack([0xB0000000 + i for i in range(128)]))

    def test_two_removes(self):
        files = {"test": program("tests/remove"), "aaaa": b"", "bbbb": b"", "cccc": b""}
        self.run_computer(["exec test"], files)
        self.assertEqual(filesystem.list_files(self.card), "test 1\ncccc 4")
        self.assertEqual(self.results, [NOT_FOUND])

    def test_copy_random_files(self):
        generator = random.Random(1)
        sources = [generator.randbytes(filesystem.BLOCK_SIZE) for _ in range(3)]
        files = {"copy": program("tests/copy")}
        files.update({f"src{i}": data for i, data in enumerate(sources)})
        # The second time CREATE reports an error, because the new files already exist.
        self.run_computer(["exec copy", "exec copy"], files)
        for i, data in enumerate(sources):
            self.assertFile(f"src{i}", data)
            self.assertFile(f"dst{i}", data)
        self.assertFile("copy", files["copy"])

    def test_example_programs(self):
        files = card.examples()
        text = files["text"].decode("ascii")
        primes = [str(n) for n in range(2, 100) if all(n % i for i in range(2, n))]
        expected = {
            "exec list": "".join(f"{name} {i}\r\n" for i, name in enumerate(files, start=1)),
            "exec prim": " ".join(primes) + " \r\n",
            "asm hsrc prog": "Assembled: prog\r\n",
            "exec prog": "Hello World!\r\n",
            "asm bsrc prog": "Error line 003\r\n",
            "exec show": text,
            "exec caps": "",
        }
        self.run_computer([*expected, "exec show"], files)
        output = "".join(f"{command}\r\n{answer}" for command, answer in expected.items())
        self.assertEqual(self.uart, f"{output}exec show\r\n{text.upper()}")

    def test_programs_changing_and_printing_random_bytes(self):
        data = bytes(random.Random(2).choices(range(1, 256), k=filesystem.BLOCK_SIZE))
        files = {"text": data, "caps": program("caps"), "show": program("show")}
        self.run_computer(["exec caps", "exec caps", "exec show"], files, timeout_ms=100)
        self.assertFile("text", data.upper())
        self.assertEqual(
            self.uart, "exec caps\r\nexec caps\r\nexec show\r\n" + data.upper().decode("latin-1")
        )

    def test_arithmetic_instructions(self):
        files = {"test": program("tests/alu"), "out0": b""}
        self.run_computer(["exec test"], files)
        self.assertFile("out0", pack(session.alu_results()))
        self.assertEqual(self.uart, "exec test\r\n")

    def test_board_session(self):
        """The test of the real board (board/test_board.py) must pass here too."""
        self.run_computer(session.COMMANDS, session.files(), timeout_ms=200)
        outputs = []
        rest = self.uart
        for command, following in zip(session.COMMANDS, [*session.COMMANDS[1:], None]):
            self.assertTrue(rest.startswith(f"{command}\r\n"), rest[:100])
            rest = rest[len(command) + 2 :]
            end = rest.index(f"{following}\r\n") if following else len(rest)
            outputs.append(rest[:end])
            rest = rest[end:]
        for name, problem in session.check(outputs):
            with self.subTest(name):
                self.assertIsNone(problem)
    def check_assembler(self, sources: list[bytes]) -> None:
        """The hardware assembler must give the same code as the Python one."""
        files = {f"in{i:02}": source for i, source in enumerate(sources)}
        self.run_computer([f"asm in{i:02} ou{i:02}" for i in range(len(sources))], files)
        for i, source in enumerate(sources):
            expected = assembler.assemble(source.decode("ascii"))
            self.assertFile(f"ou{i:02}", assembler.to_bytes(expected))
            self.assertFile(f"in{i:02}", source)
            self.assertIn(f"asm in{i:02} ou{i:02}\r\nAssembled: ou{i:02}\r\n", self.uart)

    def test_assembler_random_programs_1(self):
        generator = random.Random(1)
        self.check_assembler([random_source(generator) for _ in range(8)])

    def test_assembler_random_programs_2(self):
        generator = random.Random(2)
        self.check_assembler([random_source(generator) for _ in range(8)])

    def test_assembler_random_programs_3(self):
        generator = random.Random(3)
        self.check_assembler([random_source(generator) for _ in range(8)])

    def test_assembler_special_sources(self):
        self.check_assembler(
            [
                b"",
                b"; only a comment",
                b"HALT",
                b"LI R1,1\n" * 64,  # longest possible code
                b"LI R1,1\n" * 63 + b"LI R1,1",
                b"\n" * 500 + b"HALT R255",
                b"PRINTCHAR R1;" + b"x" * 499,
            ]
        )

    def test_assemble_and_run_programs(self):
        sources = {
            name: (PROGRAMS / f"{name}.asm").read_bytes()
            for name in ("helo", "add")
        }
        self.run_computer(
            ["asm hsrc helo", "exec helo", "asm ssrc helo", "exec helo"],
            {"hsrc": sources["helo"], "ssrc": sources["add"]},
        )
        self.assertEqual(
            self.uart,
            "asm hsrc helo\r\nAssembled: helo\r\nexec helo\r\nHello World!\r\n"
            "asm ssrc helo\r\nAssembled: helo\r\nexec helo\r\n",
        )
        self.assertEqual(self.results[1::2], [0, 42])
        self.assertEqual(filesystem.list_files(self.card), "hsrc 1\nssrc 2\nhelo 3")

    def check_assembler_errors(self, lines: list[str]) -> None:
        """Both assemblers must report an error in the same line."""
        start = "HALT\n; comment\n"
        for line in lines:
            with self.subTest(line):
                with self.assertRaises(assembler.AssemblerError) as context:
                    assembler.assemble(start + line + "\nHALT")
                self.assertEqual(context.exception.line, 3)
        files = {f"in{i:02}": (start + line + "\nHALT").encode() for i, line in enumerate(lines)}
        self.run_computer([f"asm in{i:02} out0" for i in range(len(lines))], files)
        for i, line in enumerate(lines):
            with self.subTest(line):
                self.assertIn(f"asm in{i:02} out0\r\nError line 003\r\n", self.uart)
        self.assertNotIn("out0", filesystem.list_files(self.card))

    def test_assembler_rejects_wrong_operands(self):
        self.check_assembler_errors(
            [
                "ADD R1, R2", "ADD R1, R2, R3, R4", "ADD R1 R2 R3", "ADD R1,, R2, R3",
                "ADD R1, R2, R3,", "ADD, R1, R2, R3", "HALT R1,", "HALT R1 R2", "LI R1", "WORD",
            ]
        )

    def test_assembler_rejects_wrong_registers_and_numbers(self):
        self.check_assembler_errors(
            ["ADD R1, R2, R256", "ADD R1, R2, R", "ADD R1, R2, 3", "HALT 5", "LI R1, R2",
             "LLO R1, 0x10000", "LLO R1, -1", "LI R1, 0x100000000", "LI R1, 4294967296"]
        )

    def test_assembler_rejects_wrong_literals_and_names(self):
        self.check_assembler_errors(
            ["LI R1, -2147483649", "LI R1, 0x", "LI R1, 012", "LI R1, 12AB", "LI R1, -",
             "DIVS R1, R2, R3", "MUL R1, R2, R3, R4", "PRINTCHARS R1", "AD R1, R2, R3", "5", "WORD5", "HALT!"]
        )

    def test_assembler_rejects_labels_and_expressions(self):
        self.check_assembler_errors(
            ["LABEL: HALT", "LI R1, LABEL", "LI R1, 2 + 3", "WORD 1, 2", "ORG 5", "LI R1, 'a'",
             "ASCII \"text\"", "SIZE = 5", "MOV R1, R2", "CLR R1", "NOP"]
        )

    def test_assembler_line_numbers_and_file_errors(self):
        files = {f"f{i:03}": b"" for i in range(60)}
        files |= {"ok00": b"HALT", "l010": b"\n" * 9 + b"?", "l100": b"\n" * 99 + b"?", "l512": b"\n" * 511 + b"?"}
        commands = ["asm none out0", "asm l010 out0", "asm l100 out0", "asm l512 out0", "asm ok00 out0", "asm ok00 f000"]
        messages = [
            "Not found: none", "Error line 010", "Error line 100", "Error line 512",
            "Disk full: out0", "Assembled: f000",
        ]
        self.run_computer(commands, files)
        expected = "".join(f"{a}\r\n{b}\r\n" for a, b in zip(commands, messages))
        self.assertEqual(self.uart, expected)

    def check_model(self, sources: list[str]) -> None:
        """The simulated computer has to return the same results as sim/cpu_model.py."""
        files = {
            f"p{index:03}": assembler.to_bytes(assembler.assemble(source))
            for index, source in enumerate(sources)
        }
        self.run_computer([f"exec {name}" for name in files], files)
        self.assertEqual(self.results, [cpu_model.run(words(data))[0] for data in files.values()])

    def test_random_programs_match_cpu_model(self):
        generator = random.Random(4)
        self.check_model([random_calculations(generator) for _ in range(20)])

    def test_benchmarks_match_cpu_model(self):
        self.check_model([path.read_text() for path in sorted((PROGRAMS / "benchmarks").glob("*.asm"))])

    def test_hdmi_configuration(self):
        result = _nvc("work", "-e", "--jit", "--no-save", "i2c_tb", "-r")
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("All scenarios passed", output)

    def test_arbiters_with_competing_clients(self):
        result = _nvc("work", "-e", "--jit", "--no-save", "arbiter_tb", "-r")
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("all clients finished", output)

    def run_monitor(self, terminal: bool) -> bytes:
        """Check the timing of one frame and return its pixels."""
        with tempfile.TemporaryDirectory(dir=BUILD) as directory:
            output = Path(directory, "frame.rgb")
            result = _nvc(
                "work", "-e", "--jit", "--no-save", f"-gG_TERMINAL={str(terminal).lower()}",
                f"-gG_OUTPUT={output}", "video_tb", "-r",
            )
            log = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, log)
            self.assertIn("frame finished", log)
            return output.read_bytes()

    def test_terminal_video_timing(self):
        self.run_monitor(terminal=True)

    def test_hdmi_test_picture(self):
        # assertEqual would print both pictures.
        self.assertTrue(self.run_monitor(terminal=False) == screen.test_picture())

    def test_upper_address_bits_are_ignored(self):
        files = {"test": program("tests/ram"), "helo": program("helo")}
        self.run_computer(["exec test", "exec helo"], files)
        self.assertEqual(self.results, [0x12345678, 0])
        self.assertEqual(self.uart, "exec test\r\nexec helo\r\nHello World!\r\n")


def _run_test(name: str) -> bool:
    result = subprocess.run(
        [sys.executable, "-m", "unittest", f"sim.test_system.SystemTests.{name}"],
        cwd=ROOT, text=True, capture_output=True,
    )
    passed = result.returncode == 0
    print(f"{'ok  ' if passed else 'FAIL'} {name}", flush=True)
    if not passed:
        print(result.stderr, flush=True)
    return passed


def main() -> int:
    names = sys.argv[1:] or unittest.TestLoader().getTestCaseNames(SystemTests)
    with ThreadPoolExecutor(PARALLEL_TESTS) as pool:
        passed = list(pool.map(_run_test, names))
    print(f"{sum(passed)} of {len(passed)} tests passed")
    return 0 if all(passed) else 1


if __name__ == "__main__":
    sys.exit(main())
