pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live numbers from scripts/stats.py. Set watching while something shows them.
Singleton {
	id: root
	property bool watching: false
	property var cpu: ({ name: "", usage: 0, temp: null })
	property var gpu: ({ name: "", usage: null, clock: null, maxClock: null })
	property var memory: ({ used: 0, total: 1 })
	property var disks: []
	property var network: ({ name: "", down: 0, up: 0, totalDown: 0, totalUp: 0 })

	readonly property int keep: 42
	property var downs: Array(keep).fill(0) // past speeds, oldest first
	property var ups: Array(keep).fill(0)
	signal sampled

	onWatchingChanged: if (source.running) source.tell()
	Process {
		id: source
		function tell(): void { write(root.watching ? "watch\n" : "rest\n"); }
		running: true
		stdinEnabled: true
		command: ["python3", Quickshell.shellPath("scripts/stats.py")]
		onStarted: tell()
		stdout: SplitParser {
			onRead: line => {
				const now = JSON.parse(line);
				for (const part of ["cpu", "gpu", "memory", "disks", "network"])
					if (now[part]) root[part] = now[part];
				root.downs = root.downs.slice(1).concat([now.network.down]);
				root.ups = root.ups.slice(1).concat([now.network.up]);
				root.sampled();
			}
		}
	}
}
