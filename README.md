# Computer system in FPGA
Computer system developed for Atum A3 Nano.

## Features
- Custom 32-bit CPU with 24 instructions
- File system, shell and assembler implemented in hardware, without an operating system
- Running programs from an SD card
- Assembling programs on the computer itself or on a PC (`tools/assembler.py`)
- Commands entered through UART, output shown on UART and HDMI (1920x1080, 60 Hz)

## How to run
Requirements:
 - Altera Quartus Prime Pro (compiling project and programming the board)
 - openFPGALoader (only programming)
 - Atum A3 Nano
 - microSD card (SDHC or SDXC)
 - Python 3
 
Download `computer.rbf`, `computer.sof` and `computer.jic` from the [latest release](../../releases/latest) to `quartus/output_files/` (create this folder), or build them with Quartus:
```bash
quartus_sh --flow compile quartus/computer
quartus_pfg -c quartus/output_files/computer.sof quartus/output_files/computer.rbf
quartus_pfg -c quartus/output_files/computer.sof quartus/output_files/computer.jic -o device=MT25QU128 -o flash_loader=A3CZ135BB18AE7S -o mode=ASX4
```

Program the board (until power off) with openFPGALoader:
```bash
openFPGALoader -b atumA3Nano quartus/output_files/computer.rbf
```

or with Quartus:
```bash
quartus_pgm -m jtag -o "p;quartus/output_files/computer.sof"
```

Write to the flash memory of the board (loaded at every power on, needs Quartus):
```bash
quartus_pgm -m jtag -c 1 -o "pvi;quartus/output_files/computer.jic"
```

Prepare the SD card (`init` erases it, so check the device name with `lsblk`):
```bash
sudo python3 tools/filesystem.py --device /dev/sdX init
sudo python3 -B -m board.card /dev/sdX
```

Insert the card, press `KEY0` and open the shell:
```bash
screen /dev/ttyUSB0 115200
```

Example commands:
```
exec list
asm hsrc prog
exec prog
```
