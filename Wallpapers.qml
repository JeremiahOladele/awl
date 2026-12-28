pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The wallpapers to choose from, and the one in use. Each is
// { id, name, path, kind, thumb, still, film }; kind is image, animated, video, scene or web. thumb and
// still are a small and a screen-sized picture of it, made by scripts/wallpaper.py. film, if
// there is one, is a sharp video to play instead of the scene itself.
// Moving ones can also have frame (the one picked for behind the glass), picture (that frame as a
// file) and frames (how many there are).
Singleton {
	id: root
	readonly property var list: adapter.list
	// While the picker is open, every wallpaper's picture is loaded ahead (see WallpaperView), so
	// switching is instant. Closing it lets them go.
	property bool preloading: false
	readonly property var current: list.find(w => w.id === adapter.current) ?? list[0] ?? null

	// How bright the one in use is overall, 0 to 1
	readonly property real brightness: {
		const c = average.colors[0];
		return c ? 0.299 * c.r + 0.587 * c.g + 0.114 * c.b : 0.3;
	}
	ColorQuantizer {
		id: average
		source: root.current?.thumb ? "file://" + root.current.thumb : ""
		depth: 0
		rescaleSize: 64
	}

	readonly property string cache: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/awl/wallpapers"
	function moving(w: var): bool { return !!w && w.kind !== "image"; }
	// Scenes are drawn by Wallpaper Engine, which saves a picture of frame N itself (see WallpaperView).
	function scene(w: var): bool { return !!w && !w.film && (w.kind === "scene" || w.kind === "web"); }
	function shot(w: var, n: int): string { return cache + "/" + Qt.md5(w.path).slice(0, 16) + "-shot-" + n + ".png"; }
	// Its file to decode frames from: the sharp video for pixel scenes
	function source(w: var): string { return w?.film || w?.path || ""; }
	function frameOf(w: var): int { return w?.frame ?? (scene(w) ? 5 : 0); }

	function update(id: string, extra: var): void { change(w => w.id === id ? Object.assign({}, w, extra) : w); }
	// Picks the frame of a moving wallpaper to show behind the glass.
	function pickFrame(id: string, n: int): void {
		const w = find(id);
		if (!w) return;
		if (scene(w)) return update(id, { frame: n });
		update(id, { frame: n });
		framing.want = [id, source(w), n];
		if (!framing.running) framing.next();
	}
	function countFrames(id: string): void {
		const w = find(id);
		if (!w || w.frames || counting.running || scene(w) || !moving(w)) return;
		counting.id = id;
		counting.command = ["python3", Quickshell.shellPath("scripts/wallpaper.py"), "frames", source(w)];
		counting.running = true;
	}
	Process {
		id: counting
		property string id
		stdout: SplitParser {
			onRead: line => {
				const got = JSON.parse(line);
				if (!got.error) root.update(counting.id, { frames: got.frames });
			}
		}
	}
	// One frame at a time; while you drag, only the newest one asked for is made next.
	Process {
		id: framing
		property var want: null
		property var doing: null
		function next(): void {
			if (!want) return;
			doing = want;
			want = null;
			command = ["python3", Quickshell.shellPath("scripts/wallpaper.py"), "frame", doing[1], String(doing[2])];
			running = true;
		}
		stdout: SplitParser {
			onRead: line => {
				const got = JSON.parse(line);
				const w = root.find(framing.doing[0]);
				if (!got.error && w && root.frameOf(w) === got.number) root.update(w.id, { picture: got.frame });
			}
		}
		onExited: next()
	}

	// Where to go back to after choosing a file, and what went wrong last time.
	property string note: ""
	property bool busy: helper.running
	signal added(id: string)

	function find(id: string): var { return list.find(w => w.id === id) ?? null; }
	function use(id: string): void {
		if (adapter.current === id || !find(id)) return;
		edit(state => Object.assign({}, state, { current: id }));
	}
	function rename(id: string, name: string): void {
		if (name.trim()) change(w => w.id === id ? Object.assign({}, w, { name: name.trim() }) : w);
	}
	// Only takes it off the list; the file itself stays.
	function remove(id: string): void {
		if (!find(id)) return;
		edit(state => {
			const at = state.list.findIndex(w => w.id === id);
			if (at < 0) return state;
			const current = state.current !== id ? state.current : (state.list[at + 1] ?? state.list[at - 1])?.id ?? "";
			return Object.assign({}, state, { current, list: state.list.filter(w => w.id !== id) });
		});
	}
	function change(each: var): void {
		edit(state => Object.assign({}, state, { list: Array.from(state.list, each) }));
	}

	// The config window has its own copy of this, and both write the same file. So each change is
	// kept as a step, and saving replays the steps on what the file holds by then: neither copy
	// undoes what the other just saved.
	property var steps: []
	function edit(step: var): void {
		const now = step({ filled: adapter.filled, current: adapter.current, list: Array.from(adapter.list) });
		adapter.filled = now.filled;
		adapter.current = now.current;
		adapter.list = now.list;
		steps = steps.concat([step]);
		later.restart();
	}
	function save(): void { later.restart(); }
	Timer {
		id: later
		interval: 150
		onTriggered: {
			disk.reload();
			let state;
			try {
				const read = JSON.parse(disk.text() || "{}");
				state = { filled: read.filled ?? false, current: read.current ?? "", list: Array.isArray(read.list) ? read.list : [] };
			} catch (e) {
				state = null; // unreadable: ours stands
			}
			if (state) {
				for (const step of root.steps) state = step(state);
				adapter.filled = state.filled;
				adapter.current = state.current;
				adapter.list = state.list;
			}
			root.steps = [];
			file.writeAdapter();
		}
	}
	FileView {
		id: disk
		path: file.path
		blockLoading: true
		blockAllReads: true
		printErrors: false
	}

	function chooseFile(): void { run(["pick"]); }
	function addLink(link: string): void { run(["engine", link]); }
	function run(job: var): void {
		note = "";
		helper.command = ["python3", Quickshell.shellPath("scripts/wallpaper.py")].concat(job);
		helper.running = true;
	}
	signal finished
	Process {
		id: helper
		stdout: SplitParser {
			onRead: line => {
				const got = JSON.parse(line);
				if (got.error) return root.note = got.error;
				const same = root.list.find(w => w.path === got.path);
				const id = same?.id ?? Date.now().toString(36);
				root.edit(state => state.list.some(w => w.path === got.path) ? Object.assign({}, state, { current: id })
					: Object.assign({}, state, { current: id, list: state.list.concat([Object.assign({ id }, got)]) }));
				root.added(id);
			}
		}
		onExited: root.finished()
	}

	// Called once by the shell itself: fills in the first wallpapers and any missing pictures.
	function start(): void {
		if (!adapter.filled) {
			const cachy = "/usr/share/wallpapers/cachyos-wallpapers/";
			const first = [
				["Night train", "/usr/share/hypr/wall2.png"], ["Droplet", "/usr/share/hypr/wall0.png"], ["Shards", "/usr/share/hypr/wall1.png"],
				["Skyscraper", cachy + "Skyscraper.png"], ["Green space", cachy + "CachyOS_GreenSpace.png"], ["Moon", cachy + "CachyOS_Moon.jpg"],
				["Depths", cachy + "Cachy depths 5K.png"], ["Liquid", cachy + "Liquid.png"], ["Dimensions", cachy + "Dimensions.png"]
			].map(([name, path], i) => ({ id: "first-" + i, name, path, kind: "image", thumb: "", still: "" }));
			edit(state => state.filled ? state : { filled: true, current: "first-0", list: first });
		}
		pictures.command = ["python3", Quickshell.shellPath("scripts/wallpaper.py"), "prepare"].concat(Array.from(list, w => w.path));
		pictures.running = list.length > 0;
	}
	Process {
		id: pictures
		stdout: SplitParser {
			onRead: line => {
				const got = JSON.parse(line);
				const old = root.list.find(w => w.path === got.path);
				if (got.error && !old?.thumb) root.change(w => w.path === got.path ? Object.assign({}, w, { missing: true }) : w);
				else if (!got.error && (old?.thumb !== got.thumb || (old?.film ?? "") !== (got.film ?? "") || old?.missing)) root.change(w => w.path === got.path
					? Object.assign({}, w, { thumb: got.thumb, still: got.still, kind: got.kind, film: got.film ?? "", missing: false }) : w);
			}
		}
	}

	FileView {
		id: file
		path: Settings.folder + "/wallpapers.json"
		blockLoading: true
		blockWrites: true // written before anyone reads it again
		printErrors: false
		watchChanges: true
		onFileChanged: if (!later.running) reload()
		onSaved: if (!later.running) reload()
		JsonAdapter {
			id: adapter
			property bool filled: false
			property string current: ""
			property var list: []
		}
	}
}
