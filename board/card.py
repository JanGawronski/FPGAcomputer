"""Put the example programs on the SD card.

    sudo python3 -B -m board.card /dev/sdX

--tests adds the files needed by board.test_board and board.measure. Other files on
the card stay unchanged. A new card has to be initialized first with
"tools/filesystem.py --device /dev/sdX init".
"""

import argparse
import sys
from pathlib import Path

from board import session
from tools import assembler, filesystem

PROGRAMS = Path(__file__).resolve().parent.parent / "programs"


def examples() -> dict[str, bytes]:
    """Example files for the user of the computer."""
    result = {
        name: assembler.to_bytes(assembler.assemble((PROGRAMS / f"{name}.asm").read_text()))
        for name in ("list", "helo", "prim", "show", "caps")
    }
    result["hsrc"] = (PROGRAMS / "helo.asm").read_bytes()
    result["bsrc"] = (PROGRAMS / "bsrc.asm").read_bytes()
    result["text"] = (PROGRAMS / "text.txt").read_bytes().replace(b"\n", b"\r\n")
    return result


def _check_card(device: str) -> None:
    """Refuse to write to anything that does not hold our file system."""
    removable = Path("/sys/block", Path(device).resolve().name, "removable")
    if not removable.exists() or removable.read_text().strip() != "1":
        raise RuntimeError(f"{device} is not a whole removable disk")

    metadata = filesystem._read_metadata(device)
    for cell in range(0, len(metadata), filesystem.METADATA_SIZE):
        name = metadata[cell : cell + filesystem.FILENAME_SIZE].rstrip(b"\0")
        address = int.from_bytes(metadata[cell + 4 : cell + 8], "big")
        valid = name.isascii() and name.decode("ascii").isprintable() and 0 < address < 0x10000
        if name and not valid or not name and address:
            raise RuntimeError(f"{device} does not hold the file system of the computer")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("device", help="SD card, for example /dev/sda")
    parser.add_argument("--tests", action="store_true", help="add the files of the board test")
    args = parser.parse_args()
    device = args.device
    files = examples() | (session.files() if args.tests else {})
    try:
        _check_card(device)
        metadata = filesystem._read_metadata(device)
        for name, data in files.items():
            if filesystem._find_file(metadata, filesystem._encode_name(name)) is None:
                filesystem.create_file(device, name)
            filesystem.write_file(device, name, data)
        print(filesystem.list_files(device))
    except (OSError, RuntimeError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    print("The card is ready.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
