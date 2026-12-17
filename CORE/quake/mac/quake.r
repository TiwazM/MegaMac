/* MegaMac Quake: the application's resources */
#include "Processes.r"
#include "Dialogs.r"
#include "MacTypes.r"
#include "Finder.r"
#include "Icons.r"

resource 'vers' (1) {
	0x01, 0x00, release, 0x00, verUS,
	"1.0",
	"1.0, MegaMac Quake for 68040 Macs (GPL v2)"
};

resource 'SIZE' (-1) {
	reserved, ignoreSuspendResumeEvents, reserved, cannotBackground, needsActivateOnFGSwitch,
	backgroundAndForeground, dontGetFrontClicks, ignoreChildDiedEvents, is32BitCompatible,
	notHighLevelEventAware, onlyLocalHLEvents, notStationeryAware, dontUseTextEditServices,
	reserved, reserved, reserved,
	36 * 1024 * 1024,
	22 * 1024 * 1024
};

resource 'ALRT' (128, purgeable) {
	{ 90, 80, 230, 500 }, 128,
	{ OK, visible, silent, OK, visible, silent, OK, visible, silent, OK, visible, silent },
	alertPositionMainScreen
};

resource 'DITL' (128, purgeable) {
	{
		{ 108, 330, 128, 410 }, Button { enabled, "Quit" };
		{ 10, 72, 100, 410 }, StaticText { disabled, "^0" }
	}
};
