#!/usr/bin/env python3
"""Host-side tools for the FPGA filesystem stored on an SD block device."""

import argparse
import os
import stat
import sys
from pathlib import Path

BLOCK_SIZE = 512
FILENAME_SIZE = 4
FILE_ADDRESS_SIZE = 4
METADATA_SIZE = FILENAME_SIZE + FILE_ADDRESS_SIZE
METADATA_TABLE_SIZE = 1

# LBA 0 stores metadata; files occupy one sector each.
FILE_LBA_STRIDE = 1
EMPTY_NAME = b"\0" * FILENAME_SIZE


def _require_block_device(device: str) -> None:
    if not stat.S_ISBLK(os.stat(device).st_mode):
        raise RuntimeError(f"{device} is not a block device")


def _read_exact(fd: int, size: int, offset: int) -> bytes:
    data = os.pread(fd, size, offset)
    if len(data) != size:
        raise OSError(f"short read at offset {offset}: expected {size}, got {len(data)}")
    return data


def _write_all(fd: int, data: bytes, offset: int) -> None:
    written = 0
    while written < len(data):
        count = os.pwrite(fd, data[written:], offset + written)
        if count == 0:
            raise OSError("write made no progress")
        written += count


def _encode_name(name: str) -> bytes:
    try:
        encoded = name.encode("ascii")
    except UnicodeEncodeError as exc:
        raise ValueError("filename must contain ASCII characters only") from exc
    if not encoded or len(encoded) > FILENAME_SIZE or b"\0" in encoded:
        raise ValueError(f"filename must contain 1..{FILENAME_SIZE} non-NUL ASCII bytes")
    return encoded.ljust(FILENAME_SIZE, b"\0")


def _read_metadata(device: str) -> bytes:
    _require_block_device(device)
    fd = os.open(device, os.O_RDONLY)
    try:
        return _read_exact(fd, BLOCK_SIZE * METADATA_TABLE_SIZE, 0)
    finally:
        os.close(fd)


def _find_file(metadata: bytes, name: bytes) -> tuple[int, int] | None:
    for cell in range(0, len(metadata), METADATA_SIZE):
        filename = metadata[cell : cell + FILENAME_SIZE]
        if filename == name:
            address = int.from_bytes(
                metadata[cell + FILENAME_SIZE : cell + METADATA_SIZE], byteorder="big"
            )
            return cell, address
    return None


def init(device: str) -> None:
    _require_block_device(device)
    fd = os.open(device, os.O_WRONLY)
    try:
        _write_all(fd, b"\0" * (BLOCK_SIZE * METADATA_TABLE_SIZE), 0)
        os.fsync(fd)
    finally:
        os.close(fd)


def list_files(device: str) -> str:
    metadata = _read_metadata(device)
    files = []
    for cell in range(0, len(metadata), METADATA_SIZE):
        filename = metadata[cell : cell + FILENAME_SIZE]
        if filename != EMPTY_NAME:
            address = int.from_bytes(
                metadata[cell + FILENAME_SIZE : cell + METADATA_SIZE], byteorder="big"
            )
            display_name = filename.rstrip(b"\0").decode("ascii")
            files.append(f"{display_name} {address}")
    return "\n".join(files) if files else "No files found"


def read_file(device: str, name: str) -> bytes:
    """Return file's full sector; hardware metadata stores no byte length."""
    metadata = _read_metadata(device)
    entry = _find_file(metadata, _encode_name(name))
    if entry is None:
        raise FileNotFoundError(f"file not found: {name}")
    _, file_lba = entry

    fd = os.open(device, os.O_RDONLY)
    try:
        return _read_exact(fd, BLOCK_SIZE, file_lba * BLOCK_SIZE)
    finally:
        os.close(fd)


def write_file(device: str, name: str, payload: bytes) -> None:
    """Write one sector, zero-padding shorter payloads."""
    if len(payload) > BLOCK_SIZE:
        raise ValueError(f"file exceeds single-sector limit of {BLOCK_SIZE} bytes")
    metadata = _read_metadata(device)
    entry = _find_file(metadata, _encode_name(name))
    if entry is None:
        raise FileNotFoundError(f"file not found: {name}")
    _, file_lba = entry

    fd = os.open(device, os.O_WRONLY)
    try:
        _write_all(fd, payload.ljust(BLOCK_SIZE, b"\0"), file_lba * BLOCK_SIZE)
        os.fsync(fd)
    finally:
        os.close(fd)


def create_file(device: str, name: str) -> None:
    encoded_name = _encode_name(name)
    metadata = _read_metadata(device)
    next_lba = FILE_LBA_STRIDE
    empty_cell = None

    for cell in range(0, len(metadata), METADATA_SIZE):
        filename = metadata[cell : cell + FILENAME_SIZE]
        address = int.from_bytes(
            metadata[cell + FILENAME_SIZE : cell + METADATA_SIZE], byteorder="big"
        )
        if filename == encoded_name:
            raise FileExistsError(f"file already exists: {name}")
        if filename == EMPTY_NAME and empty_cell is None:
            empty_cell = cell
        next_lba = max(next_lba, address + FILE_LBA_STRIDE)

    if empty_cell is None:
        raise OSError("metadata table is full")
    if next_lba > 0xFFFF_FFFF:
        raise OSError("no free file address remains")

    fd = os.open(device, os.O_WRONLY)
    try:
        entry = encoded_name + next_lba.to_bytes(FILE_ADDRESS_SIZE, byteorder="big")
        _write_all(fd, entry, empty_cell)
        os.fsync(fd)
    finally:
        os.close(fd)


def remove_file(device: str, name: str) -> None:
    metadata = _read_metadata(device)
    entry = _find_file(metadata, _encode_name(name))
    if entry is None:
        raise FileNotFoundError(f"file not found: {name}")
    cell, _ = entry

    fd = os.open(device, os.O_WRONLY)
    try:
        _write_all(fd, b"\0" * METADATA_SIZE, cell)
        os.fsync(fd)
    finally:
        os.close(fd)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="SD card, for example /dev/sdX")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init")
    commands.add_parser("list")

    read_parser = commands.add_parser("read", help="read one file into a host binary file")
    read_parser.add_argument("name")
    read_parser.add_argument("output")

    write_parser = commands.add_parser("write", help="write one host binary file")
    write_parser.add_argument("name")
    write_parser.add_argument("input")

    create_parser = commands.add_parser("create")
    create_parser.add_argument("name")
    remove_parser = commands.add_parser("remove")
    remove_parser.add_argument("name")
    args = parser.parse_args(argv)

    try:
        if args.command == "init":
            init(args.device)
        elif args.command == "list":
            print(list_files(args.device))
        elif args.command == "read":
            Path(args.output).write_bytes(read_file(args.device, args.name))
        elif args.command == "write":
            write_file(args.device, args.name, Path(args.input).read_bytes())
        elif args.command == "create":
            create_file(args.device, args.name)
        else:
            remove_file(args.device, args.name)
    except (OSError, RuntimeError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
