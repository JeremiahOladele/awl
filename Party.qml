pragma Singleton
import Quickshell
import QtQuick

// Whether it's New Year: December 31st and January 1st. The side panel has its fireworks page then
// (PanelPlay.qml). The show at midnight is NewYear.qml's.
Singleton {
	id: root
	property bool preview: false // to see it any day: qs -c awl ipc call newyear page true
	property real shift: 0 // ms (for tests)
	readonly property date day: new Date(clock.date.getTime() + shift)
	// (a clock that has lost its time says January 1st, years ago)
	readonly property bool eve: day.getMonth() === 11 && day.getDate() === 31
	readonly property bool on: preview || eve || (day.getMonth() === 0 && day.getDate() === 1 && day.getFullYear() > 2026)
	readonly property int year: day.getFullYear() + (day.getMonth() === 11 ? 1 : 0) // the new one
	SystemClock { id: clock; precision: SystemClock.Minutes }
}
