#!/usr/bin/env bash
# setup_mir.sh — MIR CoreXZYZ Klipper Setup Script
# Run from the directory containing printer.cfg, corexzyz.py, kin_coreyz.c
set -euo pipefail

# --- Colors ---
RED='\033[0;31m'
GRN='\033[0;32m'
YLW='\033[1;33m'
CYN='\033[0;36m'
BLD='\033[1m'
RST='\033[0m'

info()  { echo -e "${CYN}[INFO]${RST}  $*"; }
ok()    { echo -e "${GRN}[OK]${RST}    $*"; }
warn()  { echo -e "${YLW}[WARN]${RST}  $*"; }
err()   { echo -e "${RED}[ERR]${RST}   $*"; }
step()  { echo -e "\n${BLD}========== $* ==========${RST}\n"; }
pause() { echo -e "${YLW}"; read -rp ">>> $* " "$@"; echo -e "${RST}"; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KLIPPER_DIR="$HOME/klipper"
CHELPER_DIR="$KLIPPER_DIR/klippy/chelper"
KIN_DIR="$KLIPPER_DIR/klippy/kinematics"

# --- Preflight checks ---
step "1/8  Preflight Checks"

for f in printer.cfg corexzyz.py kin_coreyz.c; do
    if [[ ! -f "$SCRIPT_DIR/$f" ]]; then
        err "Missing $f in $SCRIPT_DIR — aborting."
        exit 1
    fi
    ok "Found $f"
done

if [[ ! -d "$KLIPPER_DIR" ]]; then
    err "Klipper not found at $KLIPPER_DIR — is Klipper installed?"
    exit 1
fi
ok "Klipper directory found at $KLIPPER_DIR"

# --- Build firmware ---
step "2/8  Build Klipper Firmware for RP2040"

info "Configuring Klipper build for RP2040 + USB..."
cd "$KLIPPER_DIR"

# Write .config for RP2040 USB build
cat > .config <<'EOF'
CONFIG_LOW_LEVEL_OPTIONS=y
CONFIG_MACH_RP2040=y
CONFIG_RP2040_SELECT=y
CONFIG_RP2040_HAVE_STAGE2=y
CONFIG_RP2040_FLASH_START_0100=y
CONFIG_RP2040_USB=y
CONFIG_USB=y
CONFIG_USB_VENDOR_ID=0x1d50
CONFIG_USB_DEVICE_ID=0x614e
CONFIG_USB_SERIAL_NUMBER="12345"
CONFIG_INITIAL_PINS=""
CONFIG_HAVE_GPIO=y
CONFIG_HAVE_GPIO_ADC=y
CONFIG_HAVE_GPIO_SPI=y
CONFIG_HAVE_GPIO_I2C=y
CONFIG_HAVE_GPIO_HARD_PWM=y
CONFIG_HAVE_STRICT_TIMING=y
CONFIG_HAVE_CHIPID=y
CONFIG_HAVE_STEPPER_BOTH_EDGE=y
CONFIG_HAVE_BOOTLOADER_REQUEST=y
CONFIG_INLINE_STEPPER_HACK=y
CONFIG_CLOCK_FREQ=125000000
CONFIG_FLASH_SIZE=0x200000
CONFIG_FLASH_BOOT_ADDRESS=0x10000100
CONFIG_RAM_START=0x20000000
CONFIG_RAM_SIZE=0x42000
CONFIG_STACK_SIZE=512
CONFIG_FLASH_APPLICATION_ADDRESS=0x10000100
CONFIG_FLASH_START=0x10000100
EOF

make olddefconfig
make clean
make -j"$(nproc)"

if [[ ! -f "$KLIPPER_DIR/out/klipper.uf2" ]]; then
    err "Build failed — klipper.uf2 not found."
    exit 1
fi
ok "Firmware built: $KLIPPER_DIR/out/klipper.uf2"

# --- Flash board 1 ---
step "3/8  Flash SKR Pico #1 (Primary — Movement Steppers)"

echo -e "${BLD}To flash the first SKR Pico:${RST}"
echo "  1. Unplug the board from USB"
echo "  2. Hold the BOOTSEL button on the board"
echo "  3. While holding BOOTSEL, plug the USB cable in"
echo "  4. Release BOOTSEL after ~1 second"
echo "  5. The board will mount as a USB drive (like a flash drive)"
echo ""
pause "Press Enter when the board is mounted as a USB drive..."

# Find the RP2040 mass storage mount
RPI_MOUNT=""
for mount in /media/*/RPI-RP2 /run/media/*/RPI-RP2 /mnt/*/RPI-RP2; do
    if [[ -d "$mount" ]]; then
        RPI_MOUNT="$mount"
        break
    fi
done

if [[ -z "$RPI_MOUNT" ]]; then
    # Try to find it via lsblk
    warn "Could not auto-detect mount point."
    warn "Common locations: /media/pi/RPI-RP2, /media/$USER/RPI-RP2"
    pause "Enter the mount path manually: " RPI_MOUNT
fi

if [[ ! -d "$RPI_MOUNT" ]]; then
    err "Mount point $RPI_MOUNT does not exist — aborting."
    exit 1
fi

info "Copying klipper.uf2 to $RPI_MOUNT ..."
cp "$KLIPPER_DIR/out/klipper.uf2" "$RPI_MOUNT/"
sync
ok "Board #1 flashed! It will reboot automatically."
sleep 3

# --- Flash board 2 ---
step "4/8  Flash SKR Pico #2 (Secondary — Extruders)"

echo -e "${BLD}Now flash the second SKR Pico:${RST}"
echo "  1. Unplug board #1 if you need the USB port"
echo "  2. Hold BOOTSEL on board #2"
echo "  3. Plug it in while holding BOOTSEL"
echo "  4. Release BOOTSEL"
echo ""
pause "Press Enter when board #2 is mounted as a USB drive..."

RPI_MOUNT=""
for mount in /media/*/RPI-RP2 /run/media/*/RPI-RP2 /mnt/*/RPI-RP2; do
    if [[ -d "$mount" ]]; then
        RPI_MOUNT="$mount"
        break
    fi
done

if [[ -z "$RPI_MOUNT" ]]; then
    warn "Could not auto-detect mount point."
    pause "Enter the mount path manually: " RPI_MOUNT
fi

if [[ ! -d "$RPI_MOUNT" ]]; then
    err "Mount point $RPI_MOUNT does not exist — aborting."
    exit 1
fi

info "Copying klipper.uf2 to $RPI_MOUNT ..."
cp "$KLIPPER_DIR/out/klipper.uf2" "$RPI_MOUNT/"
sync
ok "Board #2 flashed!"
sleep 3

# --- Detect serials ---
step "5/8  Detect Serial IDs"

echo -e "${BLD}Plug BOTH SKR Picos into USB now.${RST}"
pause "Press Enter when both boards are plugged in..."

sleep 2
info "Scanning /dev/serial/by-id/ ..."
echo ""

SERIALS=()
while IFS= read -r line; do
    if [[ "$line" == *rp2040* ]]; then
        SERIALS+=("$line")
        echo -e "  ${GRN}$line${RST}"
    fi
done < <(ls /dev/serial/by-id/ 2>/dev/null || true)

echo ""

if [[ ${#SERIALS[@]} -lt 2 ]]; then
    err "Found ${#SERIALS[@]} RP2040 serial(s), need 2."
    err "Make sure both boards are plugged in and flashed."
    warn "You can re-run this script after fixing the connection."
    exit 1
fi

if [[ ${#SERIALS[@]} -gt 2 ]]; then
    warn "Found ${#SERIALS[@]} RP2040 serials — showing all:"
    for i in "${!SERIALS[@]}"; do
        echo "  [$((i+1))] ${SERIALS[$i]}"
    done
    echo ""
fi

echo -e "${BLD}Which serial is Board #1 (primary — 4 movement steppers)?${RST}"
for i in "${!SERIALS[@]}"; do
    echo "  [$((i+1))] ${SERIALS[$i]}"
done
echo ""
read -rp "Enter number for Board #1: " PICK1
SERIAL_PRIMARY="/dev/serial/by-id/${SERIALS[$((PICK1-1))]}"

echo ""
echo -e "${BLD}Which serial is Board #2 (secondary — 2 extruders)?${RST}"
for i in "${!SERIALS[@]}"; do
    [[ $((i+1)) -eq "$PICK1" ]] && continue
    echo "  [$((i+1))] ${SERIALS[$i]}"
done
echo ""
read -rp "Enter number for Board #2: " PICK2
SERIAL_SECONDARY="/dev/serial/by-id/${SERIALS[$((PICK2-1))]}"

ok "Primary MCU:   $SERIAL_PRIMARY"
ok "Secondary MCU: $SERIAL_SECONDARY"

# --- Patch printer.cfg with serial IDs ---
step "6/8  Configure printer.cfg"

DEST_CFG="$SCRIPT_DIR/printer.cfg"

info "Substituting serial IDs into printer.cfg..."
sed -i "s|serial: /dev/serial/by-id/usb-Klipper_rp2040_XXXXXXXX-if00|serial: ${SERIAL_PRIMARY}|" "$DEST_CFG"
sed -i "s|serial: /dev/serial/by-id/usb-Klipper_rp2040_YYYYYYYY-if00|serial: ${SERIAL_SECONDARY}|" "$DEST_CFG"
ok "Serial IDs written to printer.cfg"

# Determine config deploy directory
CONFIG_DIR=""
if [[ -d "$HOME/printer_data/config" ]]; then
    CONFIG_DIR="$HOME/printer_data/config"
elif [[ -d "$HOME/klipper_config" ]]; then
    CONFIG_DIR="$HOME/klipper_config"
else
    warn "Could not find printer_data/config or klipper_config."
    pause "Enter your Klipper config directory: " CONFIG_DIR
fi

info "Deploying printer.cfg to $CONFIG_DIR/"
cp "$DEST_CFG" "$CONFIG_DIR/printer.cfg"
ok "printer.cfg deployed"

# --- Install kinematics module ---
step "7/8  Install CoreXZYZ Kinematics + CoreYZ Itersolve"

# Copy corexzyz.py
info "Copying corexzyz.py to $KIN_DIR/"
cp "$SCRIPT_DIR/corexzyz.py" "$KIN_DIR/corexzyz.py"
ok "corexzyz.py installed"

# Copy kin_coreyz.c
info "Copying kin_coreyz.c to $CHELPER_DIR/"
cp "$SCRIPT_DIR/kin_coreyz.c" "$CHELPER_DIR/kin_coreyz.c"
ok "kin_coreyz.c installed"

# Patch chelper __init__.py to register kin_coreyz.c
CHELPER_INIT="$CHELPER_DIR/__init__.py"

if grep -q "kin_coreyz.c" "$CHELPER_INIT"; then
    ok "kin_coreyz.c already registered in chelper/__init__.py"
else
    info "Patching chelper/__init__.py to register kin_coreyz.c..."

    # Add to source files list (after kin_corexz.c)
    if grep -q "kin_corexz.c" "$CHELPER_INIT"; then
        sed -i "/kin_corexz\.c/a\\    'kin_coreyz.c'," "$CHELPER_INIT"
        ok "Added kin_coreyz.c to chelper_source_files"
    else
        warn "Could not find kin_corexz.c reference in __init__.py."
        warn "You may need to manually add 'kin_coreyz.c' to chelper_source_files."
    fi

    # Add FFI definition (after corexz_stepper_alloc)
    if grep -q "corexz_stepper_alloc" "$CHELPER_INIT"; then
        sed -i '/corexz_stepper_alloc/a\    "struct stepper_kinematics *coreyz_stepper_alloc(char type);"' "$CHELPER_INIT"
        ok "Added coreyz_stepper_alloc to ffi_defs"
    else
        warn "Could not find corexz_stepper_alloc in __init__.py."
        warn "You may need to manually add the FFI definition."
    fi
fi

# Rebuild Klipper to compile the new C extension
info "Rebuilding Klipper (compiling C extensions)..."
cd "$KLIPPER_DIR"
make clean
make -j"$(nproc)"
ok "Klipper rebuilt with CoreYZ itersolve"

# --- Restart Klipper ---
step "8/8  Restart Klipper"

info "Restarting Klipper service..."
if systemctl is-active --quiet klipper; then
    sudo systemctl restart klipper
    sleep 2
    if systemctl is-active --quiet klipper; then
        ok "Klipper restarted successfully!"
    else
        err "Klipper failed to start. Check: sudo journalctl -u klipper -f"
        exit 1
    fi
else
    warn "Klipper service not found or not running."
    warn "Start it manually: sudo systemctl start klipper"
fi

# --- Done ---
echo ""
echo -e "${GRN}${BLD}============================================${RST}"
echo -e "${GRN}${BLD}  MIR CoreXZYZ Setup Complete!${RST}"
echo -e "${GRN}${BLD}============================================${RST}"
echo ""
echo -e "  Primary MCU (movement):   ${CYN}$SERIAL_PRIMARY${RST}"
echo -e "  Secondary MCU (extruders): ${CYN}$SERIAL_SECONDARY${RST}"
echo -e "  Config:  ${CYN}$CONFIG_DIR/printer.cfg${RST}"
echo ""
echo -e "${YLW}Next steps:${RST}"
echo "  1. Open your Klipper web UI (Mainsail/Fluidd)"
echo "  2. Check for errors in the console"
echo "  3. Tune driver_SGTHRS values for sensorless homing"
echo "  4. Run PID calibration:"
echo "       PID_CALIBRATE HEATER=extruder TARGET=200"
echo "       PID_CALIBRATE HEATER=heater_bed TARGET=60"
echo "  5. Calibrate rotation_distance for each stepper + extruder"
echo "  6. Test homing carefully — be ready to hit emergency stop!"
echo ""
