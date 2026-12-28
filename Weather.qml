pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The weather where you are, from wttr.in (it goes by where the connection comes from; no key, and
// nothing is sent but the request). Fetched when something shows it (`watching`) and the last one is
// over 20 minutes old.
Singleton {
	id: root
	property bool watching: false
	property bool known: false
	property real tempC: 0
	property string condition: ""
	property string place: ""
	property int code: 0
	property bool day: true
	property real fetchedAt: 0
	property real triedAt: 0
	readonly property bool busy: fetch.running
	readonly property bool fahrenheit: Qt.locale().measurementSystem === Locale.ImperialUSSystem
	readonly property string temperature: known ? Math.round(fahrenheit ? tempC * 9 / 5 + 32 : tempC) + (fahrenheit ? "°F" : "°C") : ""

	// wttr.in's weather codes (WWO), as one of the weather icons
	readonly property string icon: {
		const c = code;
		if (!known) return "cloud";
		if ([200, 386, 389, 392, 395].includes(c)) return "storm";
		if ([179, 182, 185, 227, 230, 317, 320, 323, 326, 329, 332, 335, 338, 350, 362, 365, 368, 371, 374, 377].includes(c)) return "snow";
		if ([176, 263, 266, 281, 284, 293, 296, 299, 302, 305, 308, 311, 314, 353, 356, 359].includes(c)) return "rain";
		if ([143, 248, 260].includes(c)) return "fog";
		if (c === 116) return day ? "partly" : "cloud";
		if (c === 119 || c === 122) return "cloud";
		return day ? "sun" : "moon";
	}

	function refresh(): void {
		if (fetch.running) return;
		triedAt = Date.now();
		fetch.running = true;
	}
	onWatchingChanged: check()
	function check(): void {
		const now = Date.now();
		if (!watching) return;
		if (now - fetchedAt > 20 * 60000 && now - triedAt > 2 * 60000) refresh();
	}
	Timer { interval: 60000; repeat: true; running: root.watching; onTriggered: root.check() }

	// "06:45 AM" on today's date
	function clockOf(text: string): real {
		const m = /(\d+):(\d+)\s*(AM|PM)/i.exec(text ?? "");
		if (!m) return NaN;
		const d = new Date();
		d.setHours((parseInt(m[1]) % 12) + (m[3].toUpperCase() === "PM" ? 12 : 0), parseInt(m[2]), 0, 0);
		return d.getTime();
	}
	function read(text: string): void {
		let all = null;
		try { all = JSON.parse(text); } catch (e) { return; }
		const now = all?.current_condition?.[0];
		if (!now) return;
		tempC = parseFloat(now.temp_C);
		code = parseInt(now.weatherCode);
		condition = now.weatherDesc?.[0]?.value?.trim() ?? "";
		place = all.nearest_area?.[0]?.areaName?.[0]?.value ?? "";
		const sky = all.weather?.[0]?.astronomy?.[0];
		const rise = clockOf(sky?.sunrise), set = clockOf(sky?.sunset), t = Date.now();
		const h = new Date().getHours();
		day = isNaN(rise) || isNaN(set) ? h >= 6 && h < 19 : t >= rise && t < set;
		known = !isNaN(tempC);
		fetchedAt = Date.now();
	}
	Process {
		id: fetch
		command: ["curl", "-sf", "--max-time", "15", "https://wttr.in/?format=j1"]
		stdout: StdioCollector { onStreamFinished: root.read(text) }
	}
}
