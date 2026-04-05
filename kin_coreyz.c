// kin_coreyz.c — CoreYZ itersolve for Klipper
//
// Motor C position =  Y + Z  (plus variant)
// Motor D position = -Y + Z  (minus variant)
//
// Install: copy to ~/klipper/klippy/chelper/kin_coreyz.c
// Then register in ~/klipper/klippy/chelper/__init__.py:
//   - Add 'kin_coreyz.c' to chelper_source_files
//   - Add to ffi_defs: struct stepper_kinematics *coreyz_stepper_alloc(char type);
// Rebuild: cd ~/klipper && make clean && make

#include <stdlib.h> // malloc
#include <string.h> // memset
#include "compiler.h" // __visible
#include "itersolve.h" // stepper_kinematics, move, AF_Y, AF_Z
#include "pyhelper.h" // errorf

static double
coreyz_stepper_plus_calc_position(struct stepper_kinematics *sk,
                                  struct move *m, double move_time)
{
    return move_get_coord(m, move_time).y + move_get_coord(m, move_time).z;
}

static double
coreyz_stepper_minus_calc_position(struct stepper_kinematics *sk,
                                   struct move *m, double move_time)
{
    return -move_get_coord(m, move_time).y + move_get_coord(m, move_time).z;
}

struct stepper_kinematics * __visible
coreyz_stepper_alloc(char type)
{
    struct stepper_kinematics *sk = malloc(sizeof(*sk));
    memset(sk, 0, sizeof(*sk));
    if (type == '+')
        sk->calc_position_cb = coreyz_stepper_plus_calc_position;
    else if (type == '-')
        sk->calc_position_cb = coreyz_stepper_minus_calc_position;
    sk->active_flags = AF_Y | AF_Z;
    return sk;
}
