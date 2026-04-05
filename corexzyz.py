# corexzyz.py — CoreXZYZ kinematics for Klipper
#
# 4 motors in two coupled pairs:
#   Rails A, B: CoreXZ plane  (A = X+Z, B = -X+Z)
#   Rails C, D: CoreYZ plane  (C = Y+Z, D = -Y+Z)
#
# Z is driven by all 4 motors simultaneously.
# X is the differential of the A/B pair.
# Y is the differential of the C/D pair.
#
# IMPORTANT: This kinematics module requires a custom C itersolve
# for the CoreYZ pair. Klipper ships corexz_stepper_alloc (for XZ)
# but has no coreyz_stepper_alloc. You must add one to
# klippy/chelper/kin_coreyz.c (see TODO below). Without it, rails
# C and D will fail at setup_itersolve().
#
# The coreyz itersolve is trivial — identical to corexz but swapping
# the x axis for y:
#   Motor C position = 0.5 * ( y + z)
#   Motor D position = 0.5 * (-y + z)

import stepper

class CoreXZYZKinematics:
    def __init__(self, toolhead, config):
        self.printer = config.get_printer()

        # --- Create 4 rails from config sections ---
        # A, B handle the CoreXZ pair; C, D handle the CoreYZ pair.
        self.rails = [
            stepper.LookupMultiRail(config.getsection('stepper_a')),
            stepper.LookupMultiRail(config.getsection('stepper_b')),
            stepper.LookupMultiRail(config.getsection('stepper_c')),
            stepper.LookupMultiRail(config.getsection('stepper_d')),
        ]

        # --- Assign C-level itersolve to each rail ---
        # CoreXZ pair: uses built-in corexz itersolve
        self.rails[0].setup_itersolve('corexz_stepper_alloc', b'+')
        self.rails[1].setup_itersolve('corexz_stepper_alloc', b'-')
        # CoreYZ pair: requires custom coreyz itersolve (see header comment)
        # TODO: If you haven't added kin_coreyz.c to chelper yet, Klipper
        # will error here. See instructions at bottom of this file.
        self.rails[2].setup_itersolve('coreyz_stepper_alloc', b'+')
        self.rails[3].setup_itersolve('coreyz_stepper_alloc', b'-')

        # --- Velocity / acceleration limits ---
        self.max_velocity, self.max_accel = toolhead.get_max_velocity()
        self.max_z_velocity = config.getfloat('max_z_velocity',
                                              self.max_velocity,
                                              above=0.,
                                              maxval=self.max_velocity)
        self.max_z_accel = config.getfloat('max_z_accel',
                                           self.max_accel,
                                           above=0.,
                                           maxval=self.max_accel)

        # --- Axis ranges from rail config ---
        # Rails A/B define X range, rails C/D define Y range.
        # Z range comes from both pairs (use rail A's range as canonical).
        # In practice, position_min/max on stepper_a sets X, stepper_c sets Y,
        # and stepper_d sets Z (the one with the physical endstop).
        for rail, axis in zip(self.rails, 'xyzz'):
            rail.setup_cartesian_itersolve_check = False  # not needed
        ranges_x = self.rails[0].get_range()
        ranges_y = self.rails[2].get_range()
        ranges_z = self.rails[3].get_range()  # Z range from the physical-endstop rail
        self.axes_min = toolhead.Coord(ranges_x[0], ranges_y[0], ranges_z[0], e=0.)
        self.axes_max = toolhead.Coord(ranges_x[1], ranges_y[1], ranges_z[1], e=0.)

        # Limits are invalid until homed (min > max means unhomed)
        self.limits = [(1.0, -1.0)] * 3

        # --- Register steppers with the toolhead trapq & step generator ---
        for s in self.get_steppers():
            s.set_trapq(toolhead.get_trapq())
            toolhead.register_step_generator(s.generate_steps)

        # --- Register motor-off handler to reset homed state ---
        self.printer.register_event_handler(
            "stepper_enable:motor_off", self._motor_off)

    def get_steppers(self):
        return [s for rail in self.rails for s in rail.get_steppers()]

    def calc_position(self, stepper_positions):
        # Forward kinematics from tagged rail positions to cartesian XYZ.
        pos = [rail.get_tag_position() for rail in self.rails]
        # A = X + Z  =>  X = (A - B) / 2
        # B = -X + Z =>  Z = (A + B) / 2
        x = 0.5 * (pos[0] - pos[1])
        z_xz = 0.5 * (pos[0] + pos[1])
        # C = Y + Z  =>  Y = (C - D) / 2
        # D = -Y + Z =>  Z = (C + D) / 2
        y = 0.5 * (pos[2] - pos[3])
        z_yz = 0.5 * (pos[2] + pos[3])
        # Average Z from both pairs to absorb mechanical error
        z = 0.5 * (z_xz + z_yz)
        return [x, y, z]

    def set_position(self, newpos, homing_axes):
        for rail in self.rails:
            rail.set_position(newpos)

    def note_z_homing(self):
        # Called after Z homing to update limits
        pass

    def home(self, homing_state):
        # Homing is delegated to [homing_override] in printer.cfg for safety
        # (coupled axes require careful sequencing). This method provides the
        # minimum rail-level homing that Klipper's homing module expects.
        for axis in homing_state.get_axes():
            rail = self.rails[axis]
            position_min, position_max = rail.get_range()
            hi = rail.get_homing_info()
            homepos = [None, None, None, None]
            homepos[axis] = hi.position_endstop
            forcepos = list(homepos)
            if hi.positive_dir:
                forcepos[axis] -= 1.5 * (hi.position_endstop - position_min)
            else:
                forcepos[axis] += 1.5 * (position_max - hi.position_endstop)
            homing_state.home_rails([rail], forcepos, homepos)

    def _home_axis(self, homing_state, axis, rail):
        # Helper kept for compatibility; real work is in home().
        pass

    def check_move(self, move):
        # Validate that the move is within homed limits and apply Z speed caps.
        limits = self.limits
        xpos, ypos = move.end_pos[:2]
        if (xpos < limits[0][0] or xpos > limits[0][1]
                or ypos < limits[1][0] or ypos > limits[1][1]):
            self._check_endstops(move)
        if not move.axes_d[2]:
            # Pure XY move — no Z speed limit needed
            return
        # Move has Z component — cap velocity and acceleration.
        # All 4 motors contribute to Z, so limit per-motor speed.
        z_ratio = move.move_d / abs(move.axes_d[2])
        move.limit_speed(self.max_z_velocity * z_ratio,
                         self.max_z_accel * z_ratio)

    def _check_endstops(self, move):
        end_pos = move.end_pos
        for i in range(3):
            if (move.axes_d[i] and
                    (end_pos[i] < self.limits[i][0]
                     or end_pos[i] > self.limits[i][1])):
                if self.limits[i][0] > self.limits[i][1]:
                    raise move.move_error("Must home axis first")
                raise move.move_error()

    def get_status(self, eventtime):
        axes = [a for a, (lo, hi) in zip("xyz", self.limits) if lo <= hi]
        return {
            'homed_axes': "".join(axes),
            'axis_minimum': self.axes_min,
            'axis_maximum': self.axes_max,
        }

    def _motor_off(self, print_time):
        # Reset limits so axes must be re-homed after motor disable.
        self.limits = [(1.0, -1.0)] * 3


def load_kinematics(toolhead, config):
    return CoreXZYZKinematics(toolhead, config)


# =============================================================================
# HOW TO ADD THE coreyz C ITERSOLVE
# =============================================================================
# Klipper has no built-in coreyz itersolve. You need to create one.
# It's nearly identical to corexz — just uses the Y axis instead of X.
#
# 1. Create klippy/chelper/kin_coreyz.c:
#
#   #include <math.h>
#   #include "compiler.h"
#   #include "itersolve.h"
#   #include "pyhelper.h"
#
#   static double
#   coreyz_stepper_plus_calc_position(struct stepper_kinematics *sk,
#                                     struct move *m, double move_time)
#   {
#       // Motor C = Y + Z
#       return move_get_coord(m, move_time).y
#            + move_get_coord(m, move_time).z;
#   }
#
#   static double
#   coreyz_stepper_minus_calc_position(struct stepper_kinematics *sk,
#                                      struct move *m, double move_time)
#   {
#       // Motor D = -Y + Z
#       return -move_get_coord(m, move_time).y
#            +  move_get_coord(m, move_time).z;
#   }
#
#   struct stepper_kinematics * __visible
#   coreyz_stepper_alloc(char type)
#   {
#       struct stepper_kinematics *sk = malloc(sizeof(*sk));
#       memset(sk, 0, sizeof(*sk));
#       if (type == '+')
#           sk->calc_position_cb = coreyz_stepper_plus_calc_position;
#       else if (type == '-')
#           sk->calc_position_cb = coreyz_stepper_minus_calc_position;
#       // Active axes: Y and Z
#       sk->active_flags = AF_Y | AF_Z;
#       return sk;
#   }
#
# 2. Register it in klippy/chelper/__init__.py — add to the
#    chelper_source_files list:
#      'kin_coreyz.c'
#
#    And add to the ffi_defs:
#      struct stepper_kinematics *coreyz_stepper_alloc(char type);
#
# 3. Rebuild Klipper:
#      cd ~/klipper && make clean && make
#
# =============================================================================