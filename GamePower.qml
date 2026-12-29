import Quickshell
import Quickshell.Services.UPower
import QtQuick

// Gaming mode's "Full power" (Config › Gaming): the performance power profile while it's on, then the
// one from before (kept in mode.json, so a restart in between doesn't lose it). A battery low enough
// for power saver comes first, and a profile you pick yourself meanwhile is left alone.
Scope {
	id: root
	property bool low: false    // power saver is due (Power.qml)
	property bool saving: false // and awl turned it on
	readonly property var names: ({ "power-saver": PowerProfile.PowerSaver, "balanced": PowerProfile.Balanced, "performance": PowerProfile.Performance })
	readonly property bool full: Mode.fullPower && PowerProfiles.hasPerformanceProfile && !low
	onFullChanged: settle.restart()
	function apply(): void {
		if (full) {
			const now = saving ? PowerProfile.Balanced : PowerProfiles.profile;
			if (Mode.powerBefore === "") Mode.powerBefore = Object.keys(names).find(k => names[k] === now) ?? "balanced";
			PowerProfiles.profile = PowerProfile.Performance;
		} else if (Mode.powerBefore !== "") {
			if (PowerProfiles.profile === PowerProfile.Performance) PowerProfiles.profile = names[Mode.powerBefore] ?? PowerProfile.Balanced;
			Mode.powerBefore = "";
		}
	}
	// a moment after the change; at the start longer, until the profiles are known
	Timer { id: settle; interval: 3000; running: true; onTriggered: { interval = 300; root.apply(); } }
}
