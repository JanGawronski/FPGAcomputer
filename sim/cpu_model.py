"""Model of the CPU used to check the VHDL processor and to count instructions.

The model decodes the opcodes of the instruction table itself and does not use
the tables of the assembler, so a mistake made in one place is noticed.
"""

MASK = 0xFFFF_FFFF
ADDRESS_MASK = 0xFFFF
LOAD_ADDRESS = 600


def signed(value: int) -> int:
    return value - (value >> 31 << 32)


ALU = {
    0x30: lambda a, b: a + b,
    0x31: lambda a, b: a - b,
    0x32: lambda a, b: a ^ b,
    0x33: lambda a, b: a | b,
    0x34: lambda a, b: a & b,
    0x35: lambda a, b: a << (b & 31),
    0x36: lambda a, b: a >> (b & 31),
    0x37: lambda a, b: signed(a) >> (b & 31),
    0x38: lambda a, b: int(signed(a) < signed(b)),
    0x39: lambda a, b: int(a < b),
    0x3A: lambda a, b: a * b,
    0x3B: lambda a, b: signed(a) * signed(b) >> 32,
    0x3C: lambda a, b: a * b >> 32,
    0x3D: lambda a, b: signed(a) * b >> 32,
}


def run(program: list[int], max_instructions: int = 1_000_000) -> tuple[int, int, dict[int, int]]:
    """Return the HALT result, the number of executed instructions and the RAM."""
    registers = [0] * 256
    ram = {LOAD_ADDRESS + i: word for i, word in enumerate(program)}
    pointer = LOAD_ADDRESS
    for count in range(1, max_instructions + 1):
        word = ram.get(pointer, 0)
        address = pointer
        pointer = pointer + 1 & ADDRESS_MASK
        opcode = word >> 24
        r1, r2, r3 = word >> 16 & 255, word >> 8 & 255, word & 255
        a, b = registers[r2], registers[r3]
        if opcode == 0x00:  # HALT
            return registers[r1], count, ram
        elif opcode == 0x10:  # LLO
            registers[r1] = registers[r1] & 0xFFFF_0000 | word & 0xFFFF
        elif opcode == 0x11:  # LHI
            registers[r1] = registers[r1] & 0xFFFF | (word & 0xFFFF) << 16
        elif opcode == 0x20:  # LOAD
            registers[r1] = ram.get(a & ADDRESS_MASK, 0)
        elif opcode == 0x21:  # STORE
            ram[a & ADDRESS_MASK] = registers[r1]
        elif opcode in ALU:
            registers[r1] = ALU[opcode](a, b) & MASK
        elif opcode in (0x50, 0x51):  # JZREL, JZABS
            if b == 0:
                registers[r1] = pointer
                pointer = (address + a if opcode == 0x50 else a) & ADDRESS_MASK
        else:
            raise ValueError(f"instruction {word:08x} at {address} isn't supported by the model")
    raise ValueError("the program didn't stop")
