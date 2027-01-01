"""Measure clock cycles in the simulated computer (requires NVC).

    python3 -m sim.measure
"""

import os
from concurrent.futures import ThreadPoolExecutor
from unittest.mock import patch

from sim import cpu_model, test_system
from tools import assembler, filesystem

CLOCK_HZ = 50_000_000
COPIES = 40

# Instruction, then the registers it needs. R1 holds a RAM address, R2 and R3 numbers.
INSTRUCTIONS = {
    "LLO, LHI": "LLO R9, 0x1234",
    **{name: f"{name} R9, R2, R3" for name in assembler.ALU_OPS},
    "LOAD": "LOAD R9, R1",
    "STORE": "STORE R2, R1",
    "JZREL (taken)": "JZREL R9, R4, R0",
    "JZREL (not taken)": "JZREL R9, R4, R2",
    "JZABS (not taken)": "JZABS R9, R4, R2",
    "PRINTCHAR": "PRINTCHAR R0",
    "FSWAIT (ready)": "FSWAIT R9",
}

# Words of the command blocks. READ overwrites the running program at RAM word 600, so
# it reads the same program again.
FILESYSTEM_COMMANDS = {
    "list": [0],
    "read": [1, "prog"],
    "write": [2, "file", 600],
    "create": [3, "new0"],
    "remove": [4, "file"],
}


class _Computer(test_system.SystemTests):
    def runTest(self) -> None:
        pass


def _cycles(source: str, files: dict[str, bytes] | None = None) -> tuple[int, int]:
    """Run one program and return its result and the number of clock cycles."""
    computer = _Computer()
    computer.setUp()
    try:
        program = assembler.to_bytes(assembler.assemble(source))
        computer.run_computer(["exec prog"], {"prog": program, **(files or {})})
        result, cycles = computer.report[0].split()
        return int(result, 16), int(cycles)
    finally:
        computer.doCleanups()


def _instruction_cycles(line: str) -> float:
    setup = "LI R1, 2000\nLI R2, 0x12345678\nLI R3, 0x9ABCDEF0\nLI R4, 1\n"
    return (_cycles(setup + f"{line}\n" * COPIES + "HALT\n")[1] - _cycles(setup + "HALT\n")[1]) / COPIES


def _filesystem_cycles(block: list[int | str]) -> int:
    def program(request: list[str]) -> str:
        code = ["FSWAIT R2", *request, "HALT R3"]
        block_address = assembler.PROGRAM_ADDRESS + 2 + len(code)  # LI has two words
        words = [int.from_bytes(word.encode("ascii"), "big") if isinstance(word, str) else word for word in block]
        return "\n".join([f"LI R1, {block_address}", *code, *(f"WORD {word}" for word in words)])

    files = {"file": bytes(range(256)) * 2}
    result, cycles = _cycles(program(["FSREQ R1", "FSWAIT R3"]), files)
    if result >> 28:
        raise RuntimeError(f"file system command {block[0]} failed: {result:08x}")
    return cycles - _cycles(program([]), files)[1]


def _benchmark(path) -> tuple[int, int, int]:
    source = path.read_text()
    program = assembler.assemble(source)
    expected, instructions, _ = cpu_model.run(program)
    result, cycles = _cycles(source)
    if result != expected:
        raise RuntimeError(f"{path.name}: result {result:08x}, the model expects {expected:08x}")
    return len(program), instructions, cycles


def main() -> None:
    test_system.setUpModule()
    benchmarks = sorted((test_system.PROGRAMS / "benchmarks").glob("*.asm"))
    # Every computer turns this check off and on again, which would disturb the other threads.
    card_is_a_file = patch.object(filesystem, "_require_block_device")
    with card_is_a_file, ThreadPoolExecutor(os.cpu_count()) as pool:
        instructions = pool.map(_instruction_cycles, INSTRUCTIONS.values())
        commands = pool.map(_filesystem_cycles, FILESYSTEM_COMMANDS.values())
        programs = pool.map(_benchmark, benchmarks)

        print("Clock cycles of one instruction")
        for name, cycles in zip(INSTRUCTIONS, instructions):
            print(f"  {name:18} {cycles:g}")
        print("\nFile system commands (the card model answers without delays)")
        for name, cycles in zip(FILESYSTEM_COMMANDS, commands):
            print(f"  {name:18} {cycles:7} cycles  {cycles / CLOCK_HZ * 1000:6.3f} ms")
        print("\nBenchmarks                words  instructions   cycles  cycles/instruction  time")
        for path, (words, count, cycles) in zip(benchmarks, programs):
            print(f"  {path.stem:22} {words:6} {count:13} {cycles:8} {cycles / count:19.2f}"
                  f"  {cycles / CLOCK_HZ * 1e6:.1f} us")


if __name__ == "__main__":
    main()
