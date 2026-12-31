import QtQuick
import Quickshell

// Runs a program (scripts/programs.py), and puts it in the Start menu. The first time one is run it asks,
// as a program can do anything you can; after that, or once it's in the Start menu, it just starts.
// One that ends straight away shows why, in its own words. A script runs in awl's terminal, where you can
// read and answer it, and it asks each time: opening one may as well be to look at it.
FilesPopup {
	id: root
	property var app
	property var namer // the box that asks for a name
	property Item middle
	property int fid: -1
	property var program: ({})
	property var ended: null // { ended: its exit code, said: its last lines }
	property bool busy: false
	readonly property bool script: program.kind === "script"
	boxWidth: 380
	onClosed: { ended = null; busy = false; }

	function ask(file: int, what: var): void {
		if (what.why) { app.say(what.why); return; }
		fid = file; program = what; ended = null;
		if (what.known && what.kind !== "script") start();
		else open();
	}
	function open(): void { show(middle); keys.forceActiveFocus(); }
	function start(): void {
		if (script) { inTerminal(fid); return; }
		const file = fid, name = program.name;
		busy = true;
		app.say(`Starting ${name}…`);
		app.backend.ask("run", { file: file }, m => {
			root.busy = false;
			if (file !== root.fid) return;
			if (m.error) { root.hide(); app.say(m.error); return; }
			root.program = Object.assign({}, root.program, { known: true });
			if (m.ended === undefined) { root.hide(); return; }
			root.ended = m;
			root.open();
		});
	}
	function inTerminal(file: int): void {
		hide();
		app.backend.ask("run", { file: file, terminal: true }, m => {
			if (m.error) { app.say(m.error); return; }
			Quickshell.execDetached({ command: ["qs", "-p", Quickshell.shellPath("Terminal.qml")], environment: { AWL_RUN: m.line, AWL_CWD: m.folder } });
		});
	}
	function add(file: int, what: var): void {
		hide();
		namer.ask({
			title: "Add to the Start menu",
			note: "It stays in its folder, and the Start menu finds it there, also after you move or rename it in Files Plus.",
			text: what.name, button: "Add",
			then: (name, done) => app.backend.ask("program-add", { file: file, name: name }, m => {
				done(m.error ?? "");
				if (m.error) return;
				app.say(`${name.trim()} is in the Start menu`);
				app.reload();
			})
		}, middle);
	}
	function remove(file: int, what: var): void {
		app.backend.ask("program-remove", { file: file }, m => { app.say(m.error ?? `${what.name} is out of the Start menu. The file stays.`); app.reload(); });
	}

	Item {
		id: keys
		Keys.onReturnPressed: if (!root.busy && !root.ended) root.start()
		Keys.onEnterPressed: if (!root.busy && !root.ended) root.start()
	}
	Column {
		x: 18
		y: 16
		width: root.boxWidth - 36
		spacing: 12
		bottomPadding: 14
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: !root.ended ? `Run ${(root.script && root.program.file) || (root.program.name ?? "")}?` : root.ended.ended === 0 ? `${root.program.name} finished straight away` : `${root.program.name} couldn't start`
			color: Theme.text
			font { pixelSize: 15; weight: Font.DemiBold }
		}
		Text {
			width: parent.width
			wrapMode: Text.Wrap
			text: root.script ? "It runs in the terminal, in its own folder. A script can do anything you can do on this computer, so only run ones you trust."
				: !root.ended ? "This is a program. It can do anything you can do on this computer, so only run ones you trust."
				: root.ended.ended === 0 ? "It may be one to use in a terminal. What it said:"
				: root.ended.said ? "What it said:" : "It stopped without saying why."
			color: Theme.textDim
			font.pixelSize: 12
		}
		Rectangle {
			visible: !!root.ended?.said
			width: parent.width
			height: Math.min(170, said.implicitHeight + 18)
			radius: 10
			color: Qt.alpha(Theme.text, 0.06)
			clip: true
			Text {
				id: said
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 9 }
				text: root.ended?.said ?? ""
				textFormat: Text.PlainText
				wrapMode: Text.WrapAnywhere
				color: Theme.text
				font { family: "monospace"; pixelSize: 11 }
			}
		}
		Row {
			anchors.right: parent.right
			spacing: 8
			PillButton { height: 32; text: root.ended ? "Close" : "Cancel"; onClicked: root.hide() }
			PillButton { height: 32; visible: !root.ended && !root.program.added && !root.script; text: "Add to Start menu"; enabled: !root.busy; onClicked: root.add(root.fid, root.program) }
			PillButton { height: 32; visible: root.script; text: "Look at it"; icon: "eye"; onClicked: { const f = root.fid; root.hide(); root.app.open(f, true); } }
			PillButton { height: 32; visible: !root.ended; text: "Run"; icon: "play"; strong: true; enabled: !root.busy; onClicked: root.start() }
			PillButton { height: 32; visible: !!root.ended; text: "Run in a terminal"; icon: "code"; strong: true; onClicked: root.inTerminal(root.fid) }
		}
	}
}
