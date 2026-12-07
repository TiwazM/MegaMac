/* MegaMac Quake: the application's resources */
#include "Processes.r"
#include "Dialogs.r"
#include "MacTypes.r"
#include "Finder.r"
#include "Icons.r"

resource 'SIZE' (-1) {
	reserved, ignoreSuspendResumeEvents, reserved, cannotBackground, needsActivateOnFGSwitch,
	backgroundAndForeground, dontGetFrontClicks, ignoreChildDiedEvents, is32BitCompatible,
	notHighLevelEventAware, onlyLocalHLEvents, notStationeryAware, dontUseTextEditServices,
	reserved, reserved, reserved,
	28 * 1024 * 1024,
	16 * 1024 * 1024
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
