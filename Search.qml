pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Quick search (start menu › Quick search): look something up without opening a browser.
// scripts/search.py reads Google's AI overview and top pages out of a hidden web view, and finds
// pictures. It is all for looking at: a page opens in the real browser, a picture can be saved or copied.
// SearchPanel.qml is what it looks like.
Singleton {
	id: root
	readonly property string script: Quickshell.shellPath("scripts/search.py")
	readonly property string home: Quickshell.env("HOME")
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/awl"

	property string query: ""      // what the answers below are for
	property bool busy: false
	property bool overviewDone: false
	property var results: []
	property bool fromDuck: false  // Google said no: the pages came from DuckDuckGo
	property string overview: ""
	property var sources: []
	property var images: []
	property bool imagesDone: false
	property string problem: ""

	property string note: ""
	function say(text: string): void { note = text; quiet.restart(); }
	Timer { id: quiet; interval: 3500; onTriggered: root.note = "" }

	// The hidden browser starts a little after the shell, so the first search is quick
	function warm(): void { Quickshell.execDetached(["python3", script, "serve"]); }

	// ---------------------------------------------------------------- recent searches
	property var recent: []
	FileView {
		id: memory
		path: root.stateDir + "/search.json"
		printErrors: false
		blockLoading: true
		onLoaded: { try { root.recent = JSON.parse(text()).recent ?? []; } catch (e) {} }
	}
	function remember(q: string): void {
		recent = [q].concat(recent.filter(r => r.toLowerCase() !== q.toLowerCase())).slice(0, 8);
		Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$1")" && printf "%s" "$2" > "$1"', "sh", memory.path, JSON.stringify({ recent: recent })]);
	}
	function forget(): void {
		recent = [];
		Quickshell.execDetached(["sh", "-c", 'printf "%s" "$2" > "$1"', "sh", memory.path, JSON.stringify({ recent: [] })]);
	}

	// ---------------------------------------------------------------- a search
	property int gen: 0
	function find(text: string): void {
		const q = text.trim();
		if (!q) return;
		gen++;
		query = q;
		results = []; overview = ""; sources = []; images = []; problem = "";
		fromDuck = false; overviewDone = false; imagesDone = false;
		busy = true;
		remember(q);
		if (asker.running) { asker.running = false; Qt.callLater(() => root.ask(q, root.gen)); }
		else ask(q, gen);
	}
	function ask(q: string, n: int): void {
		if (n !== gen) return;
		asker.forGen = n;
		asker.command = ["python3", script, "ask", q];
		asker.running = true;
	}
	function clear(): void {
		gen++;
		asker.running = false;
		query = ""; results = []; overview = ""; sources = []; images = []; problem = ""; busy = false;
	}
	Process {
		id: asker
		property int forGen: 0
		stdout: SplitParser {
			onRead: line => {
				if (asker.forGen !== root.gen) return;
				let m; try { m = JSON.parse(line); } catch (e) { return; }
				if (m.stage === "results") {
					root.results = m.results ?? [];
					root.fromDuck = m.source === "DuckDuckGo";
					if (m.error && !root.results.length) root.problem = "Could not reach the web.";
				} else if (m.stage === "overview") {
					root.overview = m.text ?? "";
					root.sources = m.sources ?? [];
				} else if (m.stage === "images") {
					root.images = m.images ?? [];
					root.imagesDone = true;
				} else if (m.stage === "done") {
					root.overviewDone = true;
					root.imagesDone = true;
				}
			}
		}
		onExited: if (forGen === root.gen) { root.busy = false; root.overviewDone = true; root.imagesDone = true; }
	}

	// ---------------------------------------------------------------- opening, saving, copying
	function open(url: string): void {
		if (/^https?:\/\//.test(url)) Quickshell.execDetached(["xdg-open", url]);
	}
	function openGoogle(): void { open("https://www.google.com/search?q=" + encodeURIComponent(query)); }
	function copyText(text: string, what: string): void {
		Quickshell.execDetached(["wl-copy", "--", text]);
		say(what + " copied");
	}
	// Markdown, as plain words for pasting
	function plain(md: string): string {
		return md.replace(/\*\*/g, "").replace(/^### /gm, "").replace(/^- /gm, "• ");
	}

	property var saving: ({}) // picture url: "save" | "copy", while it downloads
	function picture(img: var, how: string): void {
		if (saving[img.url]) return;
		const s = Object.assign({}, saving); s[img.url] = how; saving = s;
		const p = picJob.createObject(root, { img: img, how: how });
		p.running = true;
	}
	Component {
		id: picJob
		Process {
			id: job
			property var img
			property string how
			property var answer: ({})
			command: ["python3", root.script, "image", img.url, how, img.title ?? ""]
			stdout: SplitParser { onRead: line => { try { job.answer = JSON.parse(line); } catch (e) {} } }
			onExited: (code, status) => {
				const s = Object.assign({}, root.saving); delete s[img.url]; root.saving = s;
				if (answer.error) root.say(answer.error);
				else if (answer.how === "copy") root.say("Picture copied");
				else if (answer.path) { root.lastSaved = answer.path; root.say("Saved to " + answer.path.replace(root.home, "~")); }
				job.destroy();
			}
		}
	}
	property string lastSaved: ""
	function showSaved(): void {
		if (lastSaved) Quickshell.execDetached([Quickshell.shellPath("scripts/files-plus"), "show", lastSaved]);
	}
}
