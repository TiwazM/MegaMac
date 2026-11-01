/* MegaMac: the QDAccel extension - the flat code resource as 'INIT' 128 (CMakeLists.txt) */
type 'INIT' { hex string; };
resource 'INIT' (128, "QDAccel", sysheap, locked) { $$read("QDInit.flt") };
