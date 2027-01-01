"""Test the computer running on the board over UART.

    python3 -m board.test_board --sof quartus/output_files/computer.sof

--sof programs the FPGA first, which also resets the computer. The SD card has to
be prepared once with board.card. With --hdmi and a USB capture card connected to
the board, the picture is compared with the text sent over UART. The last commands
are then "hdmi test", which shows the test picture, and "hdmi terminal".
"""

import argparse
import fcntl
import glob
import os
import select
import subprocess
import sys
import termios
import time
from pathlib import Path

from board import screen, session

PORTS = "/dev/serial/by-id/*Atum_A3_Nano*"
BOOT_TIMEOUT = 15.0
COMMAND_TIMEOUT = 10.0
QUIET_TIME = 0.15


def _users_of(port: str) -> list[str]:
    """Commands of other programs that were started with this port as an argument."""
    names = {port, str(Path(port).resolve())}
    users = []
    for path in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            arguments = Path(path).read_bytes().decode(errors="replace").split("\0")
        except OSError:
            continue
        if names & set(arguments) and path != f"/proc/{os.getpid()}/cmdline":
            users.append(" ".join(arguments).strip())
    return users


class Computer:
    """The shell of the computer on the other end of the UART."""

    def __init__(self, port: str) -> None:
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
        fcntl.ioctl(self.fd, termios.TIOCEXCL)
        control = termios.tcgetattr(self.fd)[6]
        control[termios.VMIN] = control[termios.VTIME] = 0
        flags = termios.CS8 | termios.CREAD | termios.CLOCAL
        settings = [termios.IGNBRK, 0, flags, 0, termios.B115200, termios.B115200, control]
        termios.tcsetattr(self.fd, termios.TCSANOW, settings)
        self.transcript = b""

    def _read(self, timeout: float) -> bytes:
        """Read until nothing has come for the given time."""
        data = b""
        while select.select([self.fd], [], [], timeout)[0]:
            data += os.read(self.fd, 4096)
        self.transcript += data
        return data

    def _is_ready(self) -> bool:
        # The shell answers an empty line, but only when no program is running.
        os.write(self.fd, b"\r")
        answer = self._read(QUIET_TIME)
        self._late_output = answer
        return answer == b"\r\n"

    def wait_for_start(self) -> bool:
        deadline = time.monotonic() + BOOT_TIMEOUT
        while time.monotonic() < deadline:
            termios.tcflush(self.fd, termios.TCIFLUSH)
            self.transcript = b""
            if self._is_ready():
                return True
        return False

    def run(self, command: str) -> str | None:
        """Return the output of a command, or None if the computer hangs."""
        os.write(self.fd, command.encode("ascii") + b"\r")
        output = self._read(QUIET_TIME)
        deadline = time.monotonic() + COMMAND_TIMEOUT
        while not self._is_ready():
            output += self._late_output
            if time.monotonic() > deadline:
                return None
        echo = command.encode("ascii") + b"\r\n"
        if not output.startswith(echo):
            return output.decode("latin-1")
        return output[len(echo) :].decode("latin-1")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("--sof", help="program the FPGA with this file first")
    parser.add_argument("--port", help=f"serial port (default: {PORTS})")
    parser.add_argument("--hdmi", metavar="DEVICE", help="check the picture, for example /dev/video0")
    parser.add_argument("--screenshot", metavar="FILE", help="save the picture (needs --hdmi)")
    parser.add_argument("--log", metavar="FILE", help="save everything received over UART")
    args = parser.parse_args()

    port = args.port or next(iter(glob.glob(PORTS)), None)
    if port is None:
        print("The board is not connected.", file=sys.stderr)
        return 2
    users = _users_of(port)
    if users:
        print(f"{port} is already used by: {users[0]}", file=sys.stderr)
        return 2
    if not os.access(port, os.R_OK | os.W_OK):
        print(f"No access to {port}.", file=sys.stderr)
        return 2

    if args.sof:
        print(f"Programming {args.sof}", flush=True)
        result = subprocess.run(
            ["quartus_pgm", "-m", "jtag", "-o", f"p;{args.sof}"], text=True, capture_output=True
        )
        if result.returncode != 0:
            print(result.stdout + result.stderr, file=sys.stderr)
            return 2

    computer = Computer(port)
    if not computer.wait_for_start():
        print("The shell does not answer.", file=sys.stderr)
        return 2

    outputs = []
    for command in session.COMMANDS:
        output = computer.run(command)
        if output is None:
            break
        outputs.append(output)
    results = session.check(outputs)

    skipped = None
    if args.hdmi:
        if args.sof:
            try:
                problem = screen.check(args.hdmi, computer.transcript, args.screenshot)
                results.append(("HDMI picture", problem))
                computer.run("hdmi test")
                results.append(("HDMI test picture", screen.check_test_picture(args.hdmi)))
                computer.run("hdmi terminal")
                results.append(("HDMI terminal again", screen.check(args.hdmi, computer.transcript)))
            except screen.NoSignal:
                skipped = "HDMI: the capture card does not detect a signal, run the test again"
        else:
            skipped = "HDMI: can be checked only with --sof"
    if args.log:
        Path(args.log).write_bytes(computer.transcript)

    for name, problem in results:
        print(f"{'ok  ' if problem is None else 'FAIL'} {name}{'' if problem is None else ': ' + problem}")
    if skipped:
        print(f"skip {skipped}")
    failed = sum(problem is not None for _, problem in results)
    print(f"{len(results) - failed} of {len(results)} tests passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
