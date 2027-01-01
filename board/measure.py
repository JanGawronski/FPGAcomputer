"""Measure response times of the computer running on the board over UART.

    python3 -m board.measure

The SD card has to be prepared with board.card. Every time includes receiving Enter
(0.08 ms) and the delay of the USB connection. The first command doesn't use the card,
but its time can't be simply subtracted from the others: it also includes sending the
line end (0.17 ms), which the other commands do while the card is being read.
"""

import glob
import os
import select
import statistics
import sys
import time

from board import test_board

REPEATS = 60
POLL_TIME = 0.0005
CHARACTER_TIME = 10 / 115200
STREAM_TIME = 0.004  # Enters sent in advance

# Command, description, sector reads and writes done by it. The metadata table is
# kept in the FPGA, so an unknown file is reported without reading the card.
COMMANDS = [
    ("exec _non", "unknown file", 0, 0),
    ("exec _ram", "load and run a program without files", 1, 0),
    ("exec _sum", "load a program, read 3 files", 4, 0),
    ("exec _inc", "load a program, read and write 3 files", 4, 3),
    ("asm _src _obj", "read, translate and write a file", 1, 1),
]


def response_time(computer: test_board.Computer, command: str) -> float:
    """Time from Enter until the command prints its result or the shell is ready again.

    The USB converter collects received characters for up to 16 ms. While the
    command runs, a stream of Enters is sent. The shell answers them only when it
    is ready, and then the characters come one after another, so the number of
    characters in the first packet tells when the first of them was sent.
    """
    os.write(computer.fd, command.encode("ascii"))
    computer._read(0.05)
    os.write(computer.fd, b"\r")
    start = time.monotonic()
    sent = received = 0
    while received <= 2:  # the first two characters only end the line of the command
        elapsed = time.monotonic() - start
        if elapsed > 5:
            raise RuntimeError(f"{command!r} didn't finish")
        missing = int((elapsed + STREAM_TIME) / CHARACTER_TIME) - sent
        os.write(computer.fd, b"\r" * missing)
        sent += missing
        if select.select([computer.fd], [], [], POLL_TIME)[0]:
            received += len(os.read(computer.fd, 4096))
            now = time.monotonic()
    computer._read(0.05)
    return now - start - (received - 2) * CHARACTER_TIME


def main() -> int:
    port = next(iter(glob.glob(test_board.PORTS)), None)
    if port is None or test_board._users_of(port):
        print("The board is not connected or its port is in use.", file=sys.stderr)
        return 2
    computer = test_board.Computer(port)
    if not computer.wait_for_start():
        print("The shell does not answer.", file=sys.stderr)
        return 2
    times = {command: [] for command, *_ in COMMANDS}
    for _ in range(REPEATS):
        for command in times:
            times[command].append(response_time(computer, command) * 1000)
    print("command         reads  writes   mean [ms]  error  min   max")
    for command, description, reads, writes in COMMANDS:
        values = times[command]
        error = statistics.stdev(values) / len(values) ** 0.5
        print(f"{command:15} {reads:5} {writes:7} {statistics.mean(values):11.2f} {error:6.2f}"
              f" {min(values):5.1f} {max(values):5.1f}   {description}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
