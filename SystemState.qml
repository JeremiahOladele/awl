pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import QtQuick

// Network, Bluetooth and battery boiled down to what the dock shows.
// Each is { kind, title, detail } plus a level from 0 to 1 where it makes sense.
// Also what else the dock's small pill can show (Settings.pill): see `about` at the end.
Singleton {
	id: root
	readonly property var network: {
		const devices = Array.from(Networking.devices.values);
		// Only trust "no internet" when the system actually checks for it.
		const checked = Networking.canCheckConnectivity && Networking.connectivityCheckEnabled;
		const reach = checked ? Networking.connectivity : NetworkConnectivity.Full;
		const online = reach === NetworkConnectivity.Full || reach === NetworkConnectivity.Unknown;
		const detail = online ? "Connected" : reach === NetworkConnectivity.Portal ? "Sign-in needed" : "No internet";

		if (devices.some(d => d.type === DeviceType.Wired && d.connected))
			return { kind: online ? "wired" : "wired-limited", level: 1, title: "Ethernet", detail };

		const wifi = devices.filter(d => d.type === DeviceType.Wifi);
		if (wifi.length === 0) return { kind: "wifi-off", level: 0, title: "Network", detail: "Not connected" };
		if (!Networking.wifiEnabled || !Networking.wifiHardwareEnabled)
			return { kind: "wifi-off", level: 0, title: "Wi-Fi", detail: "Off" };

		const networks = wifi.reduce((all, d) => all.concat(Array.from(d.networks.values)), []);
		const current = networks.find(n => n.connected);
		if (current) return { kind: online ? "wifi" : "wifi-limited", level: current.signalStrength, title: current.name, detail };
		const joining = networks.find(n => n.state === ConnectionState.Connecting);
		if (joining) return { kind: "wifi-connecting", level: 1, title: joining.name, detail: "Connecting…" };
		return { kind: "wifi-none", level: 0, title: "Wi-Fi", detail: "Not connected" };
	}

	readonly property var bluetooth: {
		const adapter = Bluetooth.defaultAdapter;
		if (!adapter) return { kind: "off", title: "Bluetooth", detail: "Not available" };
		if (!adapter.enabled) return { kind: "off", title: "Bluetooth", detail: "Off" };
		const devices = Array.from(adapter.devices.values);
		const connected = devices.filter(d => d.connected);
		if (connected.length > 0) {
			const first = connected[0];
			return {
				kind: "connected",
				title: connected.length > 1 ? `${first.name} +${connected.length - 1}` : first.name,
				detail: first.batteryAvailable ? `Connected, ${Math.round(first.battery * 100)}% battery` : "Connected"
			};
		}
		const joining = devices.find(d => d.state === BluetoothDeviceState.Connecting);
		if (joining) return { kind: "connecting", title: joining.name, detail: "Connecting…" };
		return { kind: "on", title: "Bluetooth", detail: "On, nothing connected" };
	}

	function duration(seconds: real): string {
		const minutes = Math.round(seconds / 60);
		return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
	}

	// null on machines without a battery
	readonly property var battery: {
		const b = UPower.displayDevice;
		if (!b?.ready || !b.isPresent || !b.isLaptopBattery) return null;
		const level = b.percentage;
		const title = `${Math.round(level * 100)}%`;
		switch (b.state) {
		case UPowerDeviceState.Charging:
			return { kind: "charging", level, title, detail: b.timeToFull > 0 ? `Charging, ${duration(b.timeToFull)} to full` : "Charging" };
		case UPowerDeviceState.FullyCharged:
			return { kind: "charging", level, title, detail: "Fully charged" };
		case UPowerDeviceState.PendingCharge:
			return { kind: "plugged", level, title, detail: "Plugged in, not charging" };
		default:
			return { kind: level <= 0.2 ? "low" : "battery", level, title, detail: b.timeToEmpty > 0 ? `${duration(b.timeToEmpty)} left` : "On battery" };
		}
	}

	// ---- What the dock's small pill can show, in the order offered ----
	readonly property var choices: [
		{ id: "network", name: "Network", does: "Click for Wi-Fi" },
		{ id: "bluetooth", name: "Bluetooth", does: "Click for Bluetooth" },
		{ id: "battery", name: "Battery", does: "How full it is" },
		{ id: "volume", name: "Volume", does: "Click to mute, scroll to change" },
		{ id: "brightness", name: "Brightness", does: "Scroll to change" },
		{ id: "airplane", name: "Airplane mode", does: "Click to switch" },
		{ id: "hotspot", name: "Hotspot", does: "Click for the hotspot" },
		{ id: "mobile", name: "Mobile data", does: "Click to switch" },
		{ id: "project", name: "Project", does: "Click for screens" },
		{ id: "awake", name: "Keep awake", does: "Click to switch" },
		{ id: "gaming", name: "Gaming mode", does: "Click to switch" },
		{ id: "notifications", name: "Notifications", does: "Click to see them" },
		{ id: "clipper", name: "Clipper", does: "Click to record the screen" }
	]
	readonly property int most: 6 // the pill holds no more than this
	function choice(id: string): var { return choices.find(c => c.id === id) ?? null; }

	// { title, detail, on } of one, for the name plate beside the dock; null = not on this computer
	function about(id: string): var {
		switch (id) {
		case "network": return network;
		case "bluetooth": return bluetooth;
		case "battery": return battery;
		case "volume": {
			if (!audio) return { title: "Volume", detail: "No speakers" };
			const pct = Math.round(audio.volume * 100);
			return { title: audio.muted ? "Muted" : `Volume ${pct}%`, detail: sink?.description || "Sound", on: !audio.muted };
		}
		case "brightness":
			return light < 0 ? null : { title: `Brightness ${Math.round(light * 100)}%`, detail: "Scroll to change" };
		case "airplane":
			return { title: "Airplane mode", detail: airplane ? "On" : "Off", on: airplane };
		case "hotspot":
			return { title: "Hotspot", detail: spot === null ? "…" : !spot.on ? "Off" : spot.clients.length === 1 ? "On, 1 connected" : `On, ${spot.clients.length} connected`, on: spot?.on ?? false };
		case "mobile":
			return !(radios?.cellular ?? false) ? null : { title: "Mobile data", detail: radios.cellularOn ? "On" : "Off", on: radios.cellularOn };
		case "project": return { title: "Project", detail: "Other screens" };
		case "awake": return { title: "Keep awake", detail: Mode.awake ? "On: no dimming or sleep" : "Off", on: Mode.awake };
		case "gaming": return { title: "Gaming mode", detail: Mode.gaming ? "On" : "Off", on: Mode.gaming };
		case "notifications": return { title: "Notifications", detail: Notifs.count === 0 ? "None" : Notifs.count === 1 ? "1 waiting" : `${Notifs.count} waiting`, count: Notifs.count };
		case "clipper": {
			if (!Clipper.recording) return { title: "Clipper", detail: Clipper.busy ? Clipper.busy + "…" : "Not recording" };
			const t = Math.floor(Clipper.seconds);
			return { title: "Clipper", detail: (Clipper.paused ? "Paused at " : "Recording, ") + Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0"), on: true };
		}
		}
		return null;
	}

	// ---- Volume (the default speakers) ----
	readonly property var sink: Pipewire.defaultAudioSink
	readonly property var audio: sink?.ready ? sink.audio : null
	PwObjectTracker { objects: root.sink ? [root.sink] : [] }
	function mute(): void { if (audio) audio.muted = !audio.muted; }
	function stepVolume(by: real): void {
		if (!audio) return;
		audio.muted = false;
		audio.volume = Math.max(0, Math.min(1, Math.round((audio.volume + by) * 20) / 20));
	}

	// ---- Brightness, 0 to 1 (-1 = can't be changed here); read while the pill shows it ----
	property real light: -1
	Component.onCompleted: lamp.go() // once, so the pill's page knows whether there is one
	function stepLight(by: int): void { lamp.ask(by > 0 ? "+" + by + "%" : by + "%"); }
	Process {
		id: lamp
		property string next: ""
		function ask(change: string): void { next = change; if (!running) go(); }
		function go(): void {
			command = [Quickshell.shellPath("scripts/brightness.sh")].concat(next ? [next] : []);
			next = "";
			running = true;
		}
		stdout: StdioCollector {
			onStreamFinished: {
				const [now, max] = text.trim().split(" ").map(Number);
				root.light = max > 0 ? now / max : -1;
			}
		}
		onExited: if (next) go()
	}

	// ---- Radios and the hotspot, asked of NetworkManager now and then: while the side panel's
	// System tab is open (it sets panelLooking), or while the pill shows one of them ----
	property var radios: null
	property var spot: null
	property bool panelLooking: false
	readonly property bool pillLooking: Settings.pill.some(id => ["airplane", "hotspot", "mobile"].includes(id))
	readonly property var adapter: Bluetooth.defaultAdapter
	readonly property bool airplane: radios !== null && !radios.wifi && !(adapter?.enabled ?? false) && !(radios.cellular && radios.cellularOn)
	function look(): void {
		if (!radioCall.running) radioCall.go(["radios"], "");
		if ((panelLooking || Settings.pill.includes("hotspot")) && !spotCall.running) spotCall.go(["hotspot"], "");
	}
	SysCall { id: radioCall; onAnswered: m => { if (m.ok !== false) root.radios = m; } }
	SysCall { id: spotCall; onAnswered: m => { if (m.ok !== false) root.spot = m; } }
	SysCall { id: act; onAnswered: m => { if (m.ok === false) root.problem = m.error; root.look(); } }
	property string problem: "" // why the last switch didn't work
	Timer {
		interval: root.panelLooking ? 3000 : 8000
		repeat: true
		triggeredOnStart: true
		running: root.panelLooking || root.pillLooking
		onTriggered: root.look()
	}
	Timer {
		interval: 4000
		repeat: true
		triggeredOnStart: true
		running: Settings.pill.includes("brightness")
		onTriggered: if (!lamp.running) lamp.go()
	}

	function setWifi(on: bool): void {
		problem = "";
		radios = Object.assign({}, radios, { wifi: on });
		act.go(["radio-set", "wifi", on ? "on" : "off"], "");
	}
	function setMobile(on: bool): void {
		problem = "";
		radios = Object.assign({}, radios, { cellularOn: on });
		act.go(["radio-set", "wwan", on ? "on" : "off"], "");
	}
	function setAirplane(on: bool): void {
		problem = "";
		if (on) {
			act.go(["radio-set", "all", "off"], "");
			if (adapter) adapter.enabled = false;
		} else {
			act.go(["radio-set", radios?.cellular ? "all" : "wifi", "on"], "");
			if (adapter) adapter.enabled = true;
		}
		radios = Object.assign({}, radios, { wifi: !on, cellularOn: !on && (radios?.cellular ?? false) });
	}
	function startSpot(): void { act.go(["hotspot-start", spot.name, spot.band], spot.password); }
	function stopSpot(): void { act.go(["hotspot-stop"], ""); }
}
