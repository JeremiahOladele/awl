pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The compressor (start menu › Compress, or "Compress" in Clipper's review): a file or folder goes
// in, a strength is picked while it says about how big the result will be, and the smaller copy
// comes out, to copy or save. Saved copies get the "Compressed" tag in Files Plus. It keeps working
// with the start menu closed. The work is scripts/compress.py; CompressPanel.qml is what it looks like.
Singleton {
	id: root
	readonly property string script: Quickshell.shellPath("scripts/compress.py")
	readonly property string home: Quickshell.env("HOME")
	readonly property var names: ["Lightest", "Light", "Gentle", "Medium", "Strong", "Stronger", "Strongest"]
	readonly property int levels: names.length

	property string path: ""
	property var info: null        // what compress.py probe said
	property var estimates: []     // about how big, per strength
	property bool estimatesFinal: false
	property int level: 3
	property bool working: false
	property real progress: 0
	property real startedAt: 0
	property var result: null      // { path, bytes, level }
	property string problem: ""
	property string note: ""
	function say(text: string): void { note = text; quiet.restart(); }
	Timer { id: quiet; interval: 3500; onTriggered: root.note = "" }

	readonly property string name: path.slice(path.replace(/\/$/, "").lastIndexOf("/") + 1)
	readonly property var guess: estimates.length > level ? estimates[level] : null
	property bool startWhenReady: false

	// The strength last used, for next time
	FileView {
		id: memory
		path: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/awl/compress.json"
		printErrors: false
		blockLoading: true
		onLoaded: { try { root.level = Math.max(0, Math.min(root.levels - 1, JSON.parse(text()).level ?? 3)); } catch (e) {} }
	}
	function remember(): void {
		Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$1")" && printf "%s" "$2" > "$1"', "sh", memory.path, JSON.stringify({ level: level })]);
	}

	// A file or folder to work on; `go`: compress it as soon as it has been looked at
	function open(file: string, go: bool): void {
		if (working || !file) return;
		path = file.replace(/^file:\/\//, "");
		info = null; estimates = []; estimatesFinal = false; result = null; problem = "";
		startWhenReady = go;
		estimator.running = false;
		prober.running = false;
		prober.running = true;
	}
	function clear(): void {
		if (working) return;
		estimator.running = false;
		path = ""; info = null; estimates = []; result = null; problem = "";
	}

	Process {
		id: prober
		command: ["python3", root.script, "probe", root.path]
		stdout: StdioCollector {
			onStreamFinished: {
				let i; try { i = JSON.parse(text); } catch (e) { root.problem = "That couldn't be read."; return; }
				if (i.error) { root.problem = i.error; return; }
				root.info = i;
				if (root.startWhenReady) { root.startWhenReady = false; root.compress(); }
				else estimator.running = true;
			}
		}
	}
	Process {
		id: estimator
		command: ["python3", root.script, "estimate", root.path]
		stdout: SplitParser {
			onRead: line => {
				try { const m = JSON.parse(line); if (m.estimates) { root.estimates = m.estimates; root.estimatesFinal = m.final; } } catch (e) {}
			}
		}
	}

	function compress(): void {
		if (!info || working) return;
		remember();
		// The guesses and the work would share the processor: the guesses wait
		if (!estimatesFinal) estimator.running = false;
		result = null; problem = ""; progress = 0; startedAt = Date.now();
		working = true;
		runner.command = ["python3", script, "run", path, String(level)];
		runner.running = true;
	}
	function cancel(): void { runner.running = false; }
	Process {
		id: runner
		stdout: SplitParser {
			onRead: line => {
				let m; try { m = JSON.parse(line); } catch (e) { return; }
				if (m.progress !== undefined) root.progress = m.progress;
				else if (m.done) root.result = { path: m.done, bytes: m.bytes, level: root.level };
				else if (m.error) root.problem = m.error;
			}
		}
		onExited: (code, status) => {
			root.working = false;
			if (!root.result && !root.problem && code !== 0) root.problem = "Stopped.";
			if (!root.estimatesFinal && root.info) estimator.running = true;
			// Finished out of sight: say so
			if (root.result && (Ui.menuPage !== "compress" || Ui.menuScreen === ""))
				Quickshell.execDetached(["notify-send", "-a", "Compress", "-i", "package-x-generic", "Compressed " + root.name,
					`${Format.size(root.result.bytes)}, ${Math.max(0, Math.round((1 - root.result.bytes / root.info.bytes) * 100))}% smaller. Open Compress in the start menu to copy or save it.`]);
		}
	}
	property real now: Date.now()
	Timer { running: root.working; repeat: true; interval: 1000; onTriggered: root.now = Date.now() }
	readonly property string timeLeft: {
		if (!working || progress < 0.03) return "";
		const left = (now - startedAt) / progress * (1 - progress) / 1000;
		return left < 60 ? `about ${Math.max(1, Math.round(left))} s left` : `about ${Math.round(left / 60)} min left`;
	}

	// ---------------------------------------------------------------- with the result
	readonly property string resultName: result ? result.path.slice(result.path.lastIndexOf("/") + 1) : ""
	function copy(): void {
		if (!result) return;
		const pic = /\.(jpg|webp)$/.exec(result.path);
		if (pic) Quickshell.execDetached(["sh", "-c", 'wl-copy -t "$1" < "$2"', "sh", pic[1] === "jpg" ? "image/jpeg" : "image/webp", result.path]);
		else Quickshell.execDetached(["wl-copy", "-t", "text/uri-list", "file://" + result.path.split("/").map(encodeURIComponent).join("/")]);
		say(pic ? "Picture copied" : "Copied: paste it into a chat or a folder");
	}
	// The file picker opens in the middle of the screen, under where the compressor is: the
	// compressor steps away while it is open and comes back after.
	property string backTo: ""
	function stepAway(): void {
		if (Ui.menuScreen !== "" && Ui.menuPage === "compress") backTo = Ui.menuScreen;
		Ui.closeMenu();
	}
	function comeBack(): void {
		if (backTo !== "" && Ui.menuScreen === "") Ui.openMenu(backTo, "compress");
		backTo = "";
	}

	property string answerFile: ""
	function save(): void {
		if (!result) return;
		const dir = path.replace(/\/$/, "").replace(/\/[^/]*$/, "");
		answerFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-compress-save-" + Date.now() + ".json";
		const req = { mode: "save", title: "Save the smaller copy", app: "Compress", name: resultName,
			folder: dir || home, out: answerFile, filters: [], multiple: false };
		saver.environment = { AWL_PICK: JSON.stringify(req) };
		stepAway();
		saver.running = true;
	}
	Process {
		id: saver
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: { answer.reload(); root.comeBack(); }
	}
	FileView {
		id: answer
		path: root.answerFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response !== 0 || !a.paths?.length) return;
			const dest = decodeURIComponent(a.paths[0].replace(/^file:\/\//, ""));
			// Copied there, then tagged (Files Plus adds the file if it must)
			Quickshell.execDetached(["sh", "-c", 'cp -f "$1" "$2" && "$3" tag "$2" -t Compressed --app Compress >/dev/null 2>&1',
				"sh", root.result.path, dest, Quickshell.shellPath("scripts/files-plus")]);
			root.say("Saved to " + dest.replace(root.home, "~"));
		}
	}

	// ---------------------------------------------------------------- choosing a file
	property string pickFile: ""
	function choose(folder: bool): void {
		pickFile = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/awl-compress-pick-" + Date.now() + ".json";
		const req = { mode: folder ? "folder" : "open", title: folder ? "Pick a folder to compress" : "Pick a file to compress",
			app: "Compress", folder: home, out: pickFile, filters: [], multiple: false };
		picker.environment = { AWL_PICK: JSON.stringify(req) };
		stepAway();
		picker.running = true;
	}
	Process {
		id: picker
		command: ["qs", "-p", Quickshell.shellPath("FilePicker.qml")]
		onExited: { picked.reload(); root.comeBack(); }
	}
	FileView {
		id: picked
		path: root.pickFile
		printErrors: false
		onLoaded: {
			let a; try { a = JSON.parse(text()); } catch (e) { return; }
			if (a.response === 0 && a.paths?.length) root.open(decodeURIComponent(a.paths[0]), false);
		}
	}
}
