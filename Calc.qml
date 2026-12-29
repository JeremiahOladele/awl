pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "calc.js" as Sums

// The calculator (CalcPanel.qml, and sums typed straight into the start menu). calc.js does the
// sums; the ones finished are kept here, newest first (~/.local/state/awl/calc.json).
Singleton {
	id: root
	property string start: "" // a sum to open the calculator with
	readonly property bool degrees: adapter.degrees
	readonly property var past: adapter.past // [{ text, value }]
	readonly property real ans: past[0]?.value ?? 0

	function work(text: string): var { return Sums.work(text, { ans: ans, degrees: degrees }); }
	// The answer while a sum is still being typed: "12 × 3 +" already shows 36
	function sofar(text: string): var {
		const r = work(text);
		if (r.value !== undefined || !r.open) return r;
		const cut = text.replace(/[\s+\-−–*×·/÷^(√∛]+$/, "");
		return cut && cut !== text ? Object.assign(work(cut), { open: true }) : r;
	}
	// A sum typed in the start menu: { text, value, pretty, sure }, or null if it isn't one
	function quick(text: string): var {
		const how = Sums.looksLikeSum(text);
		if (!how) return null;
		const r = work(text);
		return r.value === undefined ? null : { text: text.trim(), value: r.value, pretty: Sums.pretty(r.value), sure: how === "sure" };
	}
	function pretty(v: real): string { return Sums.pretty(v); }
	function plain(v: real): string { return Sums.plain(v); }
	function copy(v: real): void { Quickshell.execDetached(["wl-copy", "--", Sums.plain(v)]); }

	function keep(text: string, value: real): void {
		if (past[0]?.text === text && past[0]?.value === value) return;
		adapter.past = [{ text: text, value: value }].concat(past).slice(0, 100);
		file.writeAdapter();
	}
	function forget(): void { adapter.past = []; file.writeAdapter(); }
	function setDegrees(on: bool): void { adapter.degrees = on; file.writeAdapter(); }
	FileView {
		id: file
		path: Settings.folder + "/calc.json"
		blockLoading: true
		printErrors: false
		JsonAdapter {
			id: adapter
			property bool degrees: true
			property var past: []
		}
	}
}
