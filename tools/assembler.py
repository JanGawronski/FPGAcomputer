#!/usr/bin/env python3
"""Assembler for rtl/cpu/cpu.vhd.

It accepts the same language as the hardware assembler (rtl/assembler/assembler.vhd) and
gives the same code. Every line holds at most one instruction, for example:

    ADD R1, R2, R3 ; comment

Numbers are decimal or hexadecimal (0x12AB) and may be negative. There are no labels, so
addresses are written as numbers. --list shows the address of every instruction.
"""

import argparse
import re
import sys
from pathlib import Path

PROGRAM_ADDRESS = 600  # the shell loads programs here
SOURCE_SIZE = 512
CODE_SIZE = 128
REGISTER_COUNT = 256

OS_OPS = {"HALT": 0x00, "FSREQ": 0x01, "FSWAIT": 0x02, "PRINTCHAR": 0x03}
IMMEDIATE_OPS = {"LLO": 0x10, "LHI": 0x11}
RAM_OPS = {"LOAD": 0x20, "STORE": 0x21}
ALU_OPS = {
    "ADD": 0x30, "SUB": 0x31, "XOR": 0x32, "OR": 0x33, "AND": 0x34, "SLL": 0x35, "SRL": 0x36,
    "SRA": 0x37, "SLTS": 0x38, "SLTU": 0x39, "MUL": 0x3A, "MULH": 0x3B, "MULHU": 0x3C, "MULHSU": 0x3D,
}
JUMP_OPS = {"JZREL": 0x50, "JZABS": 0x51}

BLANK = " \t\r"
LINE = re.compile(rf"[{BLANK}]*(?:([A-Za-z]+)(?:[{BLANK}]+(.*))?)?", re.DOTALL)
REGISTER = re.compile(r"[Rr]([0-9]+)")
NUMBER = re.compile(r"-?(?:0[xX][0-9A-Fa-f]+|0|[1-9][0-9]*)")


class AssemblerError(Exception):
    def __init__(self, line: int, message: str) -> None:
        super().__init__(f"line {line}: {message}")
        self.line = line


def _register(text: str) -> int:
    match = REGISTER.fullmatch(text)
    if not match or int(match[1]) >= REGISTER_COUNT:
        raise ValueError(f"expected a register R0-R{REGISTER_COUNT - 1}, got '{text}'")
    return int(match[1])


def _number(text: str) -> int:
    if not NUMBER.fullmatch(text):
        raise ValueError(f"expected a number, got '{text}'")
    value = int(text, 0)
    if not -(1 << 31) <= value < 1 << 32:
        raise ValueError(f"{text} does not fit in 32 bits")
    return value & 0xFFFF_FFFF


def _instruction(opcode: int, registers: list[int], immediate: int = 0) -> int:
    # The opcode and up to three registers have 8 bits each. An immediate has the lowest 16 bits.
    return int.from_bytes(bytes([opcode, *registers]).ljust(4, b"\0"), "big") | immediate


def _encode(name: str, operands: list[str]) -> list[int]:
    if name == "HALT" and not operands:
        operands = ["R0"]

    has_number = name in IMMEDIATE_OPS or name in ("LI", "WORD")
    if name == "WORD":
        register_count = 0
    elif name in OS_OPS or has_number:
        register_count = 1
    elif name in RAM_OPS:
        register_count = 2
    elif name in ALU_OPS or name in JUMP_OPS:
        register_count = 3
    else:
        raise ValueError(f"unknown instruction '{name}'")
    if len(operands) != register_count + has_number:
        raise ValueError(f"{name} needs {register_count + has_number} operands, got {len(operands)}")

    registers = [_register(operand) for operand in operands[:register_count]]
    if not has_number:
        return [_instruction((OS_OPS | RAM_OPS | ALU_OPS | JUMP_OPS)[name], registers)]
    number = _number(operands[-1])
    if name == "WORD":
        return [number]
    if name == "LI":
        return [
            _instruction(IMMEDIATE_OPS["LLO"], registers, number & 0xFFFF),
            _instruction(IMMEDIATE_OPS["LHI"], registers, number >> 16),
        ]
    if number > 0xFFFF:
        raise ValueError(f"{operands[-1]} does not fit in 16 bits")
    return [_instruction(IMMEDIATE_OPS[name], registers, number)]


def _assemble_lines(source: str) -> list[tuple[str, list[int]]]:
    """Every line of the source with its code."""
    result = []
    size = 0
    for line_number, line in enumerate(source.split("\0")[0].split("\n"), start=1):
        match = LINE.fullmatch(re.split("[;#]", line)[0])
        try:
            if not match:
                raise ValueError("expected an instruction")
            name, rest = match.groups(default="")
            rest = rest.strip(BLANK)
            operands = [operand.strip(BLANK) for operand in rest.split(",")] if rest else []
            code = _encode(name.upper(), operands) if name else []
            size += len(code)
            if size > CODE_SIZE:
                raise ValueError(f"the program has more than {CODE_SIZE} words")
        except ValueError as error:
            raise AssemblerError(line_number, str(error)) from None
        result.append((line, code))
    return result


def assemble(source: str) -> list[int]:
    return [word for _, code in _assemble_lines(source) for word in code]


def to_bytes(words: list[int]) -> bytes:
    return b"".join(word.to_bytes(4, "big") for word in words)


def listing(source: str) -> str:
    """The source with RAM addresses and code."""
    result = "RAM  CODE      SOURCE\n"
    address = PROGRAM_ADDRESS
    for line, code in _assemble_lines(source):
        text = line.rstrip()
        for word in code or [None]:
            columns = f"{address:<4} {word:08X}" if word is not None else " " * 13
            result += f"{columns}  {text}".rstrip() + "\n"
            address += word is not None
            text = ""
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("input", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True, help="file for the code, always 512 bytes")
    parser.add_argument("--list", type=Path, metavar="FILE", help="also write the source with addresses and code")
    args = parser.parse_args(argv)

    try:
        # Not read_text, because it would change the ends of lines.
        source = args.input.read_bytes().decode("latin-1")
        code = to_bytes(assemble(source))
        args.output.write_bytes(code.ljust(4 * CODE_SIZE, b"\0"))
        if args.list:
            args.list.write_bytes(listing(source).encode("latin-1"))
    except (AssemblerError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if len(source) > SOURCE_SIZE:
        print(
            f"warning: the source has {len(source)} characters, the hardware assembler can read only {SOURCE_SIZE}",
            file=sys.stderr,
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
