/* MegaMac Quake: the defaults that run behind id's default.cfg (cmd.c); the player's
 * config.cfg comes after them and wins. The MEGA65's keyboard has only the odd function
 * keys, so quick save and quick load sit on F7 and F9; the console is the arrow-left key
 * ("`" to the Mac). The mouse gives raw counts, hence the sensitivity. */
char mac_defaults[] =
    "bind w +forward\n" "bind s +back\n" "bind a +moveleft\n" "bind d +moveright\n"
    "bind e +moveup\n" "bind c +movedown\n"
    "bind F7 \"echo Quicksaving...; wait; save quick\"\n"
    "bind F9 \"echo Quickloading...; wait; load quick\"\n"
    "bind F3 menu_options\n" "bind F5 menu_load\n"
    "bind MOUSE1 +attack\n"
    "sensitivity 8\n" "crosshair 1\n" "lookspring 0\n"
    "cl_forwardspeed 400\n" "cl_backspeed 400\n"
    "+mlook\n";
