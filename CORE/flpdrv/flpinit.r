/* MegaMac: the Floppy driver extension - the flat code resource as 'INIT' 128 (CMakeLists.txt) */
type 'INIT' { hex string; };
resource 'INIT' (128, "MegaMac Floppy", sysheap, locked) { $$read("FlpInit.flt") };
