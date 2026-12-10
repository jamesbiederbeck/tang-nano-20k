#!/usr/bin/env python3
"""Forward MIDI from the PC to the FPGA synth over the BL616 USB serial port (fm1_midi_top, 115200 baud 8N1).

  midi_bridge.py                       forward the first ALSA raw MIDI input (e.g. the CH345 interface) to the board
  midi_bridge.py --midi /dev/snd/midiC2D0 --port /dev/ttyUSB1
  midi_bridge.py --test                play a C major arpeggio and chord, no keyboard needed
  midi_bridge.py --panic               all notes off

Raw bytes are passed through untouched (the FPGA parses running status itself).  Needs no packages: serial setup uses stty.
The BL616 serial port is only reliable after a USB replug following the first bitstream load (see EXPERIMENTS.md)."""
import argparse, glob, os, subprocess, sys, time

def find_port():
    for pat in ("/dev/serial/by-id/*if01-port0", "/dev/ttyUSB1", "/dev/ttyUSB0"):
        m = sorted(glob.glob(pat))
        if m: return m[0]
    sys.exit("no serial port found (is the Tang Nano on USB?)")

def find_midi():
    m = sorted(glob.glob("/dev/snd/midiC*D0"))
    if not m: sys.exit("no ALSA raw MIDI input in /dev/snd (try --test)")
    return m[0]

def open_port(path, baud):
    subprocess.run(["stty", "-F", path, str(baud), "raw", "-echo", "-crtscts", "cs8", "-cstopb", "-parenb"], check=True)
    return os.open(path, os.O_WRONLY)

def send(fd, *b): os.write(fd, bytes(b)); time.sleep(0.003 * len(b))

def test(fd):
    notes = [60, 64, 67, 72, 67, 64, 60]
    for n in notes:
        send(fd, 0x90, n, 100); time.sleep(0.25); send(fd, 0x80, n, 0)
    time.sleep(0.2)
    for n in (60, 64, 67): send(fd, 0x90, n, 80)            # a chord, held
    time.sleep(1.5)
    send(fd, 0xB0, 123, 0)                                   # all notes off

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port"); ap.add_argument("--midi"); ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--test", action="store_true"); ap.add_argument("--panic", action="store_true")
    a = ap.parse_args()
    fd = open_port(a.port or find_port(), a.baud)
    if a.panic: send(fd, 0xB0, 123, 0); return
    if a.test: test(fd); return
    src = os.open(a.midi or find_midi(), os.O_RDONLY)
    print("forwarding", a.midi or find_midi(), "->", a.port or find_port(), "(ctrl-c to stop)")
    try:
        while True:
            d = os.read(src, 64)
            if not d: break
            os.write(fd, d)
    except KeyboardInterrupt:
        pass
    finally:
        send(fd, 0xB0, 123, 0)

if __name__ == "__main__": main()
