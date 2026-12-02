# Halo stand for the bedside dial

A 3D-printable bedside stand for the Ember & Tide dial, the
[Elecrow CrowPanel 2.1" rotary display](../../core/embertide/dial/) (ESP32-S3, round 480×480 screen, about 79 mm across).
It holds the dial tilted back 16°, hides the dial's stepped back and its cable under a domed cap, and stands on a round
78 mm foot so it doesn't tip when you press the knob.

![The Halo stand holding the dial (the dial is drawn as a plain stand-in)](images/halo-front.png)

| Back | The three parts as they go on the print bed |
|---|---|
| ![Back of the stand: domed cap and the cable groove across the foot](images/halo-back.png) | ![Head face down, cap rim down, base foot down](images/halo-parts.png) |

**Status:** version 3.1, printed in PLA and in use on a nightstand with the dial. If you print it and something doesn't
fit, please open an issue.

## Files

| File | Part | Size (mm) | Print it |
|---|---|---|---|
| [`halo-v3.1-head.stl`](halo-v3.1-head.stl) | Head: holds the dial | 77 × 77 × 24.5 | Face down, supports only inside the bore |
| [`halo-v3.1-cap.stl`](halo-v3.1-cap.stl) | Cap: the dome over the back | 72 × 72 × 18.3 | Rim down, supports only inside the cap |
| [`halo-v3.1-base.stl`](halo-v3.1-base.stl) | Base: foot, neck and peg | 78 × 78 × 30.8 | Foot down, no supports |

The files are already oriented for printing. Assembled, it's about 103 mm to the top of the dial.

## Printing

The printed stand used these settings in OrcaSlicer: PLA, 0.4 mm nozzle, starting from the standard 0.20 mm profile
and changing only what's listed. All three parts use the same settings.

| Setting | Value | Why |
|---|---|---|
| Layer height | 0.20 mm | Plain layers; the cap's flat top and 30° dome don't need variable layer height |
| Sparse infill density | **50%** | The weight in the foot keeps the stand from tipping back when you press the knob |
| Sparse infill pattern | **Gyroid** | Strong in every direction, prints quietly |
| Walls (wall loops) | 5 | A strong neck and peg |
| Top / bottom shell layers | 6 / 5 | A clean dome and face |
| Supports | Tree (auto), on build plate only, threshold angle 30° | They end up only inside the head's bore and inside the cap, where they're hidden |
| Seam position | Aligned | One tidy seam line instead of scattered dots |
| Outer wall speed | 100 mm/s | A smoother outer surface |
| Brim | Auto | |

All three parts together take roughly 70 g of PLA at those settings.

## Putting it together

1. **Peg into the head.** The base's peg goes into the hole under the head. Five crush ribs make it a tight fit; glue it
   if you want it permanent.
2. **Dial into the head.** The dial's back sits in the bore (49 mm across, 14 mm deep) against the back plate, as it
   did in the earlier stand. With the dial pushed all the way in, there's about 1.2 mm between the dial's ring and the
   stand's rim.
3. **Cable.** Run the USB-C cable out of the slot at the bottom of the head, down the groove behind the neck and
   across the foot to the back edge. Two pairs of small bumps hold it in the groove. The groove suits a cable about
   3.3 to 5 mm thick.
4. **Cap.** Press the cap onto the back of the head with its notch over the cable. Eight crush ribs inside make it a
   tight push fit; if it's too tight on your printer, sand the ribs lightly.
5. **Feet.** Stick-on rubber feet or a strip of grip tape under the foot stop it sliding on a smooth nightstand.

## The dial

Flashing and setting up the dial itself is in [`core/embertide/dial/`](../../core/embertide/dial/) and in Studio,
Integrations (Dials), which shows the configuration for each side.

These files are covered by the project's [licence](../../LICENSE), the same as the code: free for personal use.
