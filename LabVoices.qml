pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Audio Labs' voices, shared by its window (AudioLabsView.qml) and the status menu's clean mic card.
// A voice is a set of knobs over the defaults (voicechain.py's DEFAULTS); choosing one writes all
// the knobs to ~/.config/awl/audio-labs.json, which the clean mic (voice/clean-mic.py) follows live.
// Your own voices, saved in Audio Labs, are in ~/.config/awl/audio-labs-voices.json.
Singleton {
	id: root

	readonly property var partKeys: ["body", "tone", "clarity", "grit", "hiss", "air"]
	readonly property var defaults: {
		const d = { noise: 50, natural: 0, gate: -70, lowCut: 80, pitch: 0, smooth: 0.3, soften: 0.5, softness: 0, volume: 0 };
		for (const p of partKeys) { d[p + "Level"] = 0; d[p + "Even"] = 0; }
		return d;
	}

	// ---- ready-made voices
	readonly property var voices: [
		{ name: "Natural", about: "Just you, cleaned up", set: {} },
		// tuned from a take of the user's own voice (2026-12-26): grit 6 dB and S sounds 11 dB stronger
		// than a natural voice's taper, noise-like. They found Warm and the first For you a bit deep,
		// and heard static: the room noise that "Keep it natural" let back in, lifted by smoothing
		{ name: "For you", about: "Tuned from your own take", set: { lowCut: 110, bodyLevel: -2, toneLevel: 2, gritLevel: -5, gritEven: 0.6, hissLevel: -9, hissEven: 0.6, airLevel: -5, noise: 60, smooth: 0.6, volume: 2 } },
		{ name: "Soft", about: "Warm, but lighter and gentler", set: { lowCut: 110, bodyLevel: -2, toneLevel: 1, clarityLevel: 1, gritLevel: -5, gritEven: 0.5, hissLevel: -7, hissEven: 0.5, airLevel: -3, noise: 60, smooth: 0.5, volume: 2 } },
		{ name: "Smooth", about: "Grit and static evened out", set: { gritEven: 0.85, gritLevel: -4, hissEven: 0.6, smooth: 0.7 } },
		{ name: "Clear", about: "Words come through", set: { lowCut: 100, bodyLevel: -1, clarityLevel: 3, airLevel: 2, hissEven: 0.4, smooth: 0.5 } },
		{ name: "Warm", about: "Fuller and softer", set: { lowCut: 70, bodyLevel: 3, toneLevel: 1, hissLevel: -2, airLevel: -2, gritEven: 0.5, smooth: 0.5 } },
		{ name: "Podcast", about: "Even and present", set: { bodyLevel: 2, clarityLevel: 2, airLevel: 1.5, gritEven: 0.5, hissEven: 0.5, smooth: 0.8, gate: -55 } },
		{ name: "Radio", about: "Narrow and punchy", set: { lowCut: 160, bodyLevel: -6, clarityLevel: 6, hissLevel: -6, airLevel: -12, smooth: 0.9 } },
		{ name: "Deep", about: "Lower and fuller", set: { pitch: -3, bodyLevel: 4, toneLevel: 2, smooth: 0.5 } },
		{ name: "Giant", about: "Much lower", set: { pitch: -8, bodyLevel: 6, toneLevel: 3, airLevel: -4, smooth: 0.6 } },
		{ name: "Higher", about: "Lighter and up", set: { pitch: 5, bodyLevel: -4, airLevel: 2, smooth: 0.5 } }
	]

	// ---- your own voices
	property var mine: []
	readonly property var all: mine.map(v => ({ name: v.name, about: "Your voice", set: v.set, own: true })).concat(voices)
	FileView {
		path: Quickshell.env("HOME") + "/.config/awl/audio-labs-voices.json"
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				const got = JSON.parse(text());
				if (Array.isArray(got)) root.mine = got.filter(v => v && typeof v.name === "string" && v.set && typeof v.set === "object");
			} catch (e) {}
		}
	}

	// ---- the knobs the clean mic is using now
	readonly property string knobsPath: Quickshell.env("HOME") + "/.config/awl/audio-labs.json"
	property var knobs: Object.assign({}, defaults)
	FileView {
		id: knobsFile
		path: root.knobsPath
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			try {
				const got = JSON.parse(text());
				const next = Object.assign({}, root.defaults);
				for (const k in root.defaults) if (typeof got[k] === "number") next[k] = got[k];
				root.knobs = next;
			} catch (e) {}
		}
	}
	function matches(v: var): bool {
		const want = Object.assign({}, defaults, v.set);
		return Object.keys(defaults).every(k => Math.abs((knobs[k] ?? defaults[k]) - want[k]) < 0.01);
	}
	// the voice the knobs are set to, or "" when they've been tuned by hand in Audio Labs
	readonly property string current: (all.find(v => matches(v)) ?? { name: "" }).name
	function choose(name: string): void {
		const v = all.find(x => x.name === name);
		if (!v || (v.set.pitch && !swh)) return;
		const next = Object.assign({}, defaults, v.set);
		knobs = next;
		knobsFile.setText(JSON.stringify(next, null, 2) + "\n");
	}

	// pitch needs swh-plugins
	property bool swh: true
	Process {
		running: true
		command: ["sh", "-c", "ls /usr/lib/ladspa 2>/dev/null"]
		stdout: StdioCollector { onStreamFinished: { const l = text.split("\n"); root.swh = l.includes("sc4m_1916.so") && l.includes("pitch_scale_1194.so"); } }
	}
}
