import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import assembler, filesystem


class AssemblerTests(unittest.TestCase):
    def assertCode(self, source: str, expected: list[int]) -> None:
        self.assertEqual([f"{word:08x}" for word in assembler.assemble(source)], [f"{word:08x}" for word in expected])

    def test_encodes_every_instruction_format(self):
        self.assertCode(
            "HALT\nHALT R4\nFSREQ R5\nFSWAIT R6\nPRINTCHAR R7\nLLO R1, 0xABCD\nLHI R255, 1\nLI R3, 0x12345678\n"
            "LOAD R1, R2\nSTORE R3, R4\nADD R1, R2, R3\nMULHSU R5, R6, R7\nJZREL R9, R10, R11\nJZABS R9, R10, R11",
            [
                0x00000000, 0x00040000, 0x01050000, 0x02060000, 0x03070000, 0x1001ABCD, 0x11FF0001,
                0x10035678, 0x11031234, 0x20010200, 0x21030400, 0x30010203, 0x3D050607, 0x50090A0B, 0x51090A0B,
            ],
        )

    def test_numbers_and_comments(self):
        self.assertCode(
            "WORD -1\nword 4294967295 ; text\n\n; comment\n\tWord\t0XaB # text\r\nWORD -0x80000000\nWORD 0;",
            [0xFFFFFFFF, 0xFFFFFFFF, 0xAB, 0x80000000, 0],
        )

    def test_source_ends_with_zero_character(self):
        self.assertCode("WORD 1\n\0error", [1])

    def test_error_has_line_number(self):
        for line in ("DIVS R1, R2, R3", "ADD R1, R2", "LLO R1, 65536", "HALT R256", "a: HALT", "WORD 1 + 2", "MOV R1, R2"):
            with self.subTest(line), self.assertRaises(assembler.AssemblerError) as context:
                assembler.assemble(f"HALT\n\n{line}\nHALT")
            self.assertEqual(context.exception.line, 3)

    def test_program_size_limit(self):
        self.assertEqual(len(assembler.assemble("HALT\n" * assembler.CODE_SIZE)), 128)
        with self.assertRaises(assembler.AssemblerError):
            assembler.assemble("HALT\n" * (assembler.CODE_SIZE + 1))

    def test_output_file_and_listing(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output, listing = (Path(directory, name) for name in ("a.asm", "a.bin", "a.lst"))
            source.write_text("; test\nLI R1, 5\nHALT\n")
            self.assertEqual(assembler.main([str(source), "-o", str(output), "--list", str(listing)]), 0)
            self.assertEqual(output.read_bytes(), bytes.fromhex("10010005 11010000").ljust(512, b"\0"))
            self.assertEqual(
                listing.read_text(),
                "RAM  CODE      SOURCE\n               ; test\n600  10010005  LI R1, 5\n601  11010000\n602  00000000  HALT\n\n",
            )
            source.write_text("HALT\nERROR")
            self.assertEqual(assembler.main([str(source), "-o", str(output)]), 1)


class FilesystemTests(unittest.TestCase):
    def test_binary_file_round_trip_matches_hardware_metadata(self):
        payload = bytes(range(256))
        with tempfile.TemporaryDirectory() as directory:
            device = str(Path(directory) / "sd.img")
            Path(device).touch()
            source = Path(directory) / "input.bin"
            output = Path(directory) / "output.bin"
            source.write_bytes(payload)
            with patch.object(filesystem, "_require_block_device"):
                filesystem.init(device)
                filesystem.create_file(device, "test")
                self.assertEqual(
                    filesystem.main(["--device", device, "write", "test", str(source)]),
                    0,
                )
                self.assertEqual(
                    filesystem.main(["--device", device, "read", "test", str(output)]),
                    0,
                )
                self.assertEqual(output.read_bytes(), payload.ljust(filesystem.BLOCK_SIZE, b"\0"))
                self.assertEqual(filesystem.list_files(device), "test 1")
                filesystem.create_file(device, "next")
                self.assertEqual(filesystem.list_files(device), "test 1\nnext 2")
                filesystem.remove_file(device, "test")
                self.assertEqual(filesystem.list_files(device), "next 2")
                filesystem.remove_file(device, "next")
                self.assertEqual(filesystem.list_files(device), "No files found")


if __name__ == "__main__":
    unittest.main()
