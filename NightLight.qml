pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// Night light: the screen warmer (less blue), only when you turn it on (Settings › Display, or
// "Lex, night light on"). Hyprland tints the screen with a small shader written here, whose colour
// comes from the warmth picked: 6500 K is the screen as it is, lower is warmer.
Singleton {
	id: root
	readonly property bool on: Settings.nightLight
	readonly property int warmth: Settings.nightWarmth
	property bool started: false
	function start(): void { started = true; settle.restart(); }
	// Settings can change twice in a row (a file read again): what's wanted is applied once it settles,
	// and again if it changed meanwhile, so the screen always ends up as the settings say
	onOnChanged: settle.restart()
	onWarmthChanged: if (on) settle.restart()
	Timer { id: settle; interval: 250; onTriggered: root.apply() }
	property bool again: false

	// A colour temperature as how much of red, green and blue is kept (Tanner Helland's fit of the
	// black-body colours), so 6500 K is about white and 2500 K deep orange.
	function tint(k: int): var {
		const t = k / 100;
		const r = t <= 66 ? 255 : 329.698727446 * Math.pow(t - 60, -0.1332047592);
		const g = t <= 66 ? 99.4708025861 * Math.log(t) - 161.1195681661 : 288.1221695283 * Math.pow(t - 60, -0.0755148492);
		const b = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * Math.log(t - 10) - 305.0447927307;
		const c = v => Math.max(0, Math.min(1, v / 255));
		return [c(r), c(g), c(b)];
	}
	readonly property string dir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/awl"
	// A new file for each warmth: Hyprland reads a shader again only when the path changes
	readonly property string shader: dir + "/night-light-" + warmth + ".frag"
	function apply(): void {
		if (!started) return;
		if (writer.running || hypr.running) { again = true; return; }
		if (!on) { hypr.set(""); return; }
		const c = tint(warmth);
		writer.command = ["sh", "-c", 'mkdir -p "$1" && rm -f "$1"/night-light-*.frag && printf "%s" "$3" > "$2"', "sh", dir, shader,
			"#version 300 es\n// awl night light: " + warmth + " K\nprecision highp float;\nin vec2 v_texcoord;\nuniform sampler2D tex;\nout vec4 fragColor;\n"
			+ "void main() {\n    vec4 c = texture(tex, v_texcoord);\n    fragColor = vec4(c.r * " + c[0].toFixed(4) + ", c.g * " + c[1].toFixed(4) + ", c.b * " + c[2].toFixed(4) + ", c.a);\n}\n"];
		writer.made = shader;
		writer.running = true;
	}
	Process { id: writer; property string made: ""; onExited: code => { if (code === 0 && root.on && !root.again) hypr.set(made); else root.done(); } }
	function done(): void { if (again) { again = false; apply(); } }
	Process {
		id: hypr
		onExited: root.done()
		function set(path: string): void {
			command = ["hyprctl", "eval", `hl.config({ decoration = { screen_shader = "${path}" } })`];
			running = true;
		}
	}

	// qs -p ~/.config/quickshell/awl/shell.qml ipc call night toggle
	IpcHandler {
		target: "night"
		function toggle(): bool { Settings.set("nightLight", !Settings.nightLight); return Settings.nightLight; }
		function on(): void { Settings.set("nightLight", true); }
		function off(): void { Settings.set("nightLight", false); }
	}
}
