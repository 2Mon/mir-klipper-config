# MIR Klipper Config

Klipper configuration for the [MIR](https://github.com/Apsu/Mir) 3D printer — a differential 3-axis parallel printer using **CoreXZYZ kinematics** with 4 motors driving X, Y, and Z.

## Hardware
- **2× BTT SKR Pico v1.0** (RP2040)
  - Board 1 (primary): 4 movement steppers (CoreXZ + CoreYZ)
  - Board 2 (secondary): 2 extruder steppers (shared hotend)
- **TMC2209** drivers with sensorless homing (X/Y) + physical Z endstop
- Dual extruders into a single hotend

## Kinematics
4 motors in two coupled H-Bot pairs:

| Motor | Formula | Pair |
|-------|---------|------|
| A | X + Z | CoreXZ |
| B | −X + Z | CoreXZ |
| C | Y + Z | CoreYZ |
| D | −Y + Z | CoreYZ |

## Files
| File | Description |
|------|-------------|
| `printer.cfg` | Main Klipper configuration |
| `corexzyz.py` | Custom kinematics plugin for Klipper |
| `kin_coreyz.c` | C itersolve for the CoreYZ motor pair (Klipper chelper extension) |
| `setup_mir.sh` | Interactive setup script — flash boards, install everything, configure serials |

## Setup
Copy all files to your Klipper host (e.g. Raspberry Pi) and run:

```bash
chmod +x setup_mir.sh
./setup_mir.sh
```

The script walks you through flashing both SKR Picos, detecting serial IDs, installing the kinematics code, and restarting Klipper.

## After Setup
1. Tune `driver_SGTHRS` for sensorless homing
2. Run PID calibration for hotend and bed
3. Calibrate `rotation_distance` for all steppers
4. Test homing carefully — be ready for emergency stop!

## Credits
Printer design: [Apsu/Mir](https://github.com/Apsu/Mir)
