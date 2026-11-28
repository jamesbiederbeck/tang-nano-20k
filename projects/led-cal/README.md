# led-cal: read the board LEDs with a webcam

`ledcam.py read` photographs the Tang Nano 20K's six LEDs (`/dev/video0`) and prints which are lit, plus the decoded
`fm1-fm-core` self-test result (PASS, or FAIL with the mismatch count modulo 4).

- `ledcal.v`: nine fixed LED patterns (`on`, `off`, `a` = LED0,2,4, `b` = LED1,3,5, `pass`, `f0`..`f3`), one APIO env each
  (`apio build -e on`, and so on; they build in about 9 s).
- `ledcam.py calibrate`: loads each pattern, photographs it, writes `library.json`.
- `ledcam.py validate`: reloads the patterns in random order and checks each is recognised from one fresh frame.
- Method and numbers: see "Reading the LEDs with a webcam" in `../fm1-fm-core/EXPERIMENTS.md`. In short, compare the
  blue channel of each LED patch against a per-LED threshold; red saturates and a lit LED lights its neighbours.
- The patch coordinates and `library.json` are for the present camera mounting and lighting. Recalibrate if either changes.
- Needs ffmpeg, numpy and Pillow (not OpenCV). Camera brightness is set to 5 and autofocus on by the script.
