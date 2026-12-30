import Quickshell
import QtQuick

// Midnight on New Year's Eve: fireworks over every screen, and "Happy New Year" with the new year
// (NewYearShow.qml), for a quarter of a minute. Clicks and keys go on to what's below.
// If the computer is asleep, locked or in gaming mode as the year turns, it waits: it comes the first
// time you're back that day. Once a year (Settings.newYearSeen).
// To see it any day: qs -c awl ipc call newyear now
Scope {
	id: root
	property bool free: true // somebody can see it: the screens are on, not locked, no game
	property int year: 0 // the one coming in, while it shows
	readonly property bool showing: year > 0
	property var now: () => new Date() // (for tests)

	function show(which: int): void {
		if (showing) return;
		year = which;
		over.restart();
	}
	function look(): void {
		const d = now(), y = d.getFullYear();
		// (a computer whose clock has lost its time says it is January 1st, years ago)
		if (!free || showing || d.getMonth() !== 0 || d.getDate() !== 1 || y < 2027 || Settings.newYearSeen >= y) return;
		Settings.set("newYearSeen", y);
		show(y);
	}
	SystemClock { precision: SystemClock.Minutes; onDateChanged: if (!settling.running) root.look() } // as the minute turns
	onFreeChanged: if (free) settling.restart()
	Timer { id: settling; interval: 2500; running: true; onTriggered: root.look() }
	Timer { id: over; interval: 16000; onTriggered: root.year = 0 }

	Variants {
		model: root.showing ? Quickshell.screens : []
		NewYearShow {
			required property ShellScreen modelData
			screen: modelData
			year: root.year
		}
	}
}
