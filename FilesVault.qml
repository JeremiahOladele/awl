import Quickshell
import Quickshell.Io
import QtQuick

// Vaults in Files Plus (scripts/vault.py): encrypted folders that open with a key drive, your
// fingerprint or a code. Holds the list of vaults and the boxes for opening one, locking chosen files
// into one, and the recovery code shown when one is made. Place it over the whole window.
Item {
	id: root
	required property var app
	anchors.fill: parent
	z: 60

	property alias codeText: codeField.text   // what's in the fields (for tests)
	property alias nameText: nameField.text
	property alias newCodeText: newCode.text
	property var list: []   // the vaults: id, name, how, open, folder, keyName, keyIn
	property var keys: []   // key drives made in Drive Manager: id, name, plugged
	property bool ready: true
	property bool busy: false
	property string problem: ""
	readonly property var howNames: ({ key: "Key drive", finger: "Fingerprint", code: "Code" })

	function refresh(): void { if (!lister.running) lister.running = true; }
	Process {
		id: lister
		command: ["python3", Quickshell.shellPath("scripts/vault.py"), "list"]
		stdout: StdioCollector {
			onStreamFinished: {
				try {
					const m = JSON.parse(text);
					root.list = m.vaults; root.keys = m.keys; root.ready = m.ready;
				} catch (e) {}
			}
		}
	}
	Timer { interval: 2500; running: root.app.visible ?? true; repeat: true; triggeredOnStart: true; onTriggered: root.refresh() }

	// One vault.py job at a time; what's typed (a code) goes in on stdin, never on the command line.
	// A job asked for while one runs waits its turn. What comes after a job runs only once its process
	// has fully ended and its answer is in: starting the next one (make → open → move the files in)
	// from inside the last one's ending lost the next one's answer, and Files Plus stayed "Opening…".
	property var after: null
	property string typed: ""
	property var waiting: []   // [args, typed, then] asked for while a job ran
	property var answer: null  // the job's answer, once its output has ended
	function job(args, typed, then) {
		if (worker.running || busy) { waiting = waiting.concat([[args, typed, then]]); return; }
		busy = true; problem = ""; after = then; root.typed = typed; answer = null;
		worker.command = ["python3", Quickshell.shellPath("scripts/vault.py")].concat(args);
		worker.running = true;
	}
	function settle(): void { // both the output ended and the process exited
		if (worker.running || answer === null) return;
		const m = answer, then = after;
		answer = null; after = null; busy = false;
		refresh();
		Qt.callLater(() => {
			if (then) then(m);
			if (!busy && waiting.length) { const next = waiting[0]; waiting = waiting.slice(1); job(next[0], next[1], next[2]); }
		});
	}
	Process {
		id: worker
		stdinEnabled: true
		// always a line, even an empty one: a job that reads one never waits on nothing
		onStarted: { write(root.typed + "\n"); root.typed = ""; }
		stdout: StdioCollector {
			onStreamFinished: {
				let m;
				try { m = JSON.parse(text.trim().split("\n").pop()); } catch (e) { m = { ok: false, error: "It stopped without saying why." }; }
				root.answer = m;
				root.settle();
			}
		}
		onRunningChanged: if (!running) { root.settle(); noAnswer.restart(); }
	}
	// a job still going after 2 minutes is stuck (each step inside gives up within a minute): stop it,
	// so the vault boxes don't stay "Opening…" or "Making it…" for good
	Timer {
		interval: 120000
		running: worker.running
		onTriggered: { root.answer = { ok: false, error: "It got stuck, so it was stopped. Try again." }; worker.signal(15); }
	}
	// it ended but its output never came: don't stay busy for ever
	Timer {
		id: noAnswer
		interval: 1500
		onTriggered: if (!worker.running && root.busy && root.answer === null) { root.answer = { ok: false, error: "It stopped without saying why." }; root.settle(); }
	}

	// ---------------------------------------------------------------- opening a vault
	property var opening: null  // the vault the box is for
	property bool recovering: false
	property var thenOpen: null // what to do once it's open (show it, or put files in)
	function unlock(v, from, then) {
		if (v.open) { (then ?? root.show)(v.folder); return; }
		opening = v; recovering = false; problem = ""; thenOpen = then ?? null; codeField.text = ""; recoveryField.text = "";
		unlockBox.show(from ?? middle);
		if (v.how === "code") codeField.take();
		else if (v.how === "finger" || v.keyIn) tryOpen();
	}
	function tryOpen(): void {
		const v = opening;
		if (!v || busy) return;
		const typed = recovering ? recoveryField.text : v.how === "code" ? codeField.text : "";
		job(["open", v.id].concat(recovering ? ["recover"] : []), typed, m => {
			if (!m.ok) { root.problem = m.error; codeField.text = ""; return; }
			unlockBox.hide();
			const then = root.thenOpen ?? root.show;
			root.thenOpen = null;
			then(m.folder);
		});
	}
	function show(folder: string): void { root.app.show("folder:" + folder); }
	// the key drive was just plugged in while the box waits for it
	onListChanged: if (unlockBox.visible && opening && opening.how === "key" && !recovering && !busy) {
		const now = list.find(v => v.id === opening.id);
		if (now && now.keyIn && !opening.keyIn) { opening = now; tryOpen(); }
	}

	function lock(v, force): void {
		job(["lock", v.id].concat(force ? ["force"] : []), "", m => {
			if (!m.ok) { root.app.say(m.error); root.stuck = v.id; return; }
			root.stuck = "";
			if (root.app.view.startsWith("folder:" + v.folder)) root.app.show("all");
			else root.app.reload();
			root.app.say(`${v.name} is locked`);
		});
	}
	property string stuck: "" // a vault that wouldn't lock: the next click locks it anyway

	// ---------------------------------------------------------------- taking files out, deleting a vault
	// the open vault a folder view is in, if it is in one
	function vaultAt(view: string): var {
		return list.find(v => v.open && (view === "folder:" + v.folder || view.startsWith("folder:" + v.folder + "/"))) ?? null;
	}
	// out of the vault, back to the folders they came from (none given: everything in it)
	function takeOut(v, paths, then): void {
		job(["take", v.id].concat(paths), "", m => {
			const n = (m.moved ?? []).length;
			root.app.say(m.ok ? (n === 1 ? "1 file taken out of " + v.name : n + " files taken out of " + v.name) : m.error);
			root.app.chosen = {};
			root.app.picked = -1; root.app.file = null;
			root.app.reload();
			if (m.ok && then) then();
		});
	}
	property var deleting: null // the vault the delete box is for
	property bool sureDelete: false
	function askDelete(v, from): void {
		deleting = v; sureDelete = false;
		deleteBox.show(from ?? middle);
	}
	function deleteNow(v): void {
		const gone = () => root.job(["delete", v.id], "", m => {
			root.app.say(m.ok ? `${v.name} is deleted` : m.error);
			if (root.app.view.startsWith("folder:" + v.folder)) root.app.show("all");
		});
		if (!v.open) { gone(); return; }
		job(["lock", v.id, "force"], "", m => { if (m.ok) gone(); else root.app.say(m.error); });
	}
	// keep what's in it: open it if need be, take everything out, then delete it
	function emptyAndDelete(v): void {
		deleteBox.hide();
		unlock(v, middle, () => root.takeOut(v, [], () => root.deleteNow(Object.assign({}, v, { open: true }))));
	}

	component VFlat: Rectangle { // a plain button
		id: flat
		property string text
		property string icon
		property bool on: false
		signal clicked
		implicitWidth: row.width + 22
		height: 32
		radius: 9
		opacity: enabled ? 1 : 0.4
		color: Qt.alpha(Theme.text, on ? 0.16 : hit.pressed ? 0.16 : hit.containsMouse ? 0.08 : 0.03)
		border { width: on ? 1 : 0; color: Qt.alpha(Theme.slider, 0.6) }
		Row {
			id: row
			anchors.centerIn: parent
			spacing: 6
			Icon { visible: flat.icon !== ""; name: flat.icon; size: 15; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
			Text { text: flat.text; color: Theme.text; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
		}
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: flat.clicked() }
	}

	Item { id: middle; x: (root.width - 320) / 2; y: root.height / 2 - 150; width: 1; height: 1 }

	FilesPopup {
		id: deleteBox
		boxWidth: 320
		onClosed: { root.deleting = null; root.sureDelete = false; }
		Column {
			x: 16
			y: 14
			width: 288
			spacing: 10
			Row {
				spacing: 8
				Icon { name: "trash"; size: 18; color: Theme.danger; anchors.verticalCenter: parent.verticalCenter }
				Text { text: "Delete " + (root.deleting?.name ?? "") + "?"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			}
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "Keep what's in it by moving it back out first: each file goes back to the folder it came from. Files you deleted in it go with the vault."
					+ (root.deleting && !root.deleting.open ? " The vault opens first." : "")
				color: Theme.textDim
				font.pixelSize: 12
			}
			PillButton {
				height: 34
				width: parent.width
				text: "Move files out, then delete"
				icon: "unlock"
				strong: true
				enabled: !root.busy
				onClicked: root.emptyAndDelete(root.deleting)
			}
			PillButton {
				height: 34
				width: parent.width
				text: root.sureDelete ? "Sure? It's gone for good" : "Delete it with everything in it"
				icon: "trash"
				tone: Theme.danger
				enabled: !root.busy
				onClicked: {
					if (!root.sureDelete) { root.sureDelete = true; return; }
					const v = root.deleting;
					deleteBox.hide();
					root.deleteNow(v);
				}
			}
			Item { width: 1; height: 2 }
		}
	}

	FilesPopup {
		id: unlockBox
		boxWidth: 320
		onClosed: root.opening = null
		Column {
			x: 16
			y: 14
			width: 288
			spacing: 10
			Row {
				spacing: 8
				Icon { name: "lock"; size: 18; color: Theme.slider; anchors.verticalCenter: parent.verticalCenter }
				Text { text: "Open " + (root.opening?.name ?? ""); color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			}
			// key drive
			Text {
				visible: root.opening?.how === "key" && !root.recovering
				width: parent.width
				wrapMode: Text.Wrap
				text: root.busy ? "Opening…" : root.opening?.keyIn ? "Its key drive is plugged in." : `Plug in its key drive${root.opening?.keyName ? " (" + root.opening.keyName + ")" : ""}: it opens by itself.`
				color: Theme.textDim
				font.pixelSize: 13
			}
			// fingerprint
			Row {
				visible: root.opening?.how === "finger" && !root.recovering
				spacing: 10
				Icon { name: "finger"; size: 30; color: root.busy ? Theme.slider : Theme.textDim; anchors.verticalCenter: parent.verticalCenter }
				Text {
					width: 240
					wrapMode: Text.Wrap
					anchors.verticalCenter: parent.verticalCenter
					text: root.busy ? "Touch the fingerprint reader." : "Try your finger again."
					color: Theme.text
					font.pixelSize: 13
				}
			}
			// code
			Field {
				id: codeField
				visible: root.opening?.how === "code" && !root.recovering
				width: parent.width
				height: 38
				hint: "Its code"
				icon: "lock"
				hidden: true
				onTextChanged: { const d = text.replace(/\D/g, ""); if (d !== text) text = d; }
				onAccepted: root.tryOpen()
			}
			// recovery code
			Text {
				visible: root.recovering
				width: parent.width
				wrapMode: Text.Wrap
				text: "Type the recovery code you were given when the vault was made."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Field { id: recoveryField; visible: root.recovering; width: parent.width; height: 38; hint: "xxxxxxxx-xxxxxxxx-…"; icon: "key"; onAccepted: root.tryOpen() }
			Text { visible: root.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.problem; color: Theme.warning; font.pixelSize: 12 }
			Row {
				spacing: 8
				PillButton {
					visible: root.recovering || root.opening?.how === "code" || root.opening?.how === "finger" && !root.busy
					height: 32
					text: root.opening?.how === "finger" && !root.recovering ? "Try again" : "Open"
					strong: true
					enabled: !root.busy
					onClicked: root.tryOpen()
				}
				VFlat {
					text: root.recovering ? "Back" : "Use the recovery code"
					icon: "key"
					enabled: !root.busy
					onClicked: { root.recovering = !root.recovering; root.problem = ""; if (root.recovering) recoveryField.take(); }
				}
			}
			Item { width: 1; height: 2 }
		}
	}

	// ---------------------------------------------------------------- locking chosen files into a vault
	property var files: []     // paths to move in
	readonly property bool canFinger: !Finger.known || Finger.reader
	property string how: "key"
	property string keyId: ""
	function lockFiles(paths, from): void {
		files = paths; problem = ""; nameField.text = ""; newCode.text = "";
		how = keys.some(k => k.plugged) ? "key" : list.length && (how !== "finger" || root.canFinger) ? how : root.canFinger ? "finger" : "code";
		keyId = keys.find(k => k.plugged)?.id ?? "";
		making = list.length === 0;
		lockBox.show(from ?? middle);
		if (making) nameField.take();
	}
	property bool making: false
	function into(v): void {
		lockBox.hide();
		unlock(v, middle, folder => root.moveIn(v));
	}
	function moveIn(v): void {
		job(["add", v.id].concat(files), "", m => {
			root.app.say(m.ok ? `${m.moved.length === 1 ? "1 file" : m.moved.length + " files"} locked in ${v.name}` : m.error);
			root.app.chosen = {};
			root.app.picked = -1; root.app.file = null;
			root.app.reload();
		});
	}
	function makeIt(): void {
		const name = nameField.text.trim() || "Vault";
		if (how === "code" && newCode.text.length < 4) { problem = "The code needs at least 4 digits."; return; }
		if (how === "key" && !keyId) { problem = "Plug in a key drive first (or make one in Drive Manager)."; return; }
		job(["make", name, how].concat(how === "key" ? [keyId] : []), how === "code" ? newCode.text : "", m => {
			if (!m.ok) { root.problem = m.error; return; }
			const code = how === "code" ? newCode.text : "";
			newCode.text = "";
			lockBox.hide();
			root.recovery = m.recovery;
			root.recoveryFor = name;
			root.recoveryHow = how;
			// the recovery code first, straight away, whatever happens next; then open it and move the
			// files in behind it
			recoveryBox.show(middle);
			root.job(["open", m.id], code, o => {
				if (!o.ok) { root.app.say(o.error); return; }
				const v = { id: m.id, name: name, folder: o.folder };
				if (root.files.length) root.moveIn(v); else root.show(o.folder);
			});
		});
	}

	FilesPopup {
		id: lockBox
		boxWidth: 340
		Column {
			x: 16
			y: 14
			width: 308
			spacing: 10
			Text {
				text: root.files.length ? `Lock ${root.files.length === 1 ? "this file" : root.files.length + " files"} in a vault` : "Make a vault"
				color: Theme.text
				font { pixelSize: 15; weight: Font.DemiBold }
			}
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				visible: !root.ready
				text: "Vaults need gocryptfs: sudo pacman -S gocryptfs"
				color: Theme.warning
				font.pixelSize: 12
			}
			// the vaults there are
			Repeater {
				model: root.making ? [] : root.list
				Rectangle {
					required property var modelData
					width: parent.width
					height: 38
					radius: 10
					color: Qt.alpha(Theme.text, intoHit.containsMouse ? 0.1 : 0.04)
					Icon { x: 10; anchors.verticalCenter: parent.verticalCenter; name: modelData.open ? "unlock" : "lock"; size: 16; color: Theme.slider }
					Text { x: 36; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
					Text {
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: modelData.open ? "open" : root.howNames[modelData.how]
						color: Theme.textDim
						font.pixelSize: 11
					}
					MouseArea { id: intoHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.into(modelData) }
				}
			}
			VFlat { visible: !root.making; text: "New vault"; icon: "plus"; onClicked: { root.making = true; nameField.take(); } }
			// a new vault
			Column {
				visible: root.making
				width: parent.width
				spacing: 10
				Field { id: nameField; width: parent.width; height: 38; hint: "Name it (like “Taxes”)"; icon: "lock" }
				Text { text: "It opens with"; color: Theme.textDim; font.pixelSize: 12 }
				Row {
					spacing: 6
					Repeater {
						// no fingerprint reader (Finger.qml): no vaults that open with a finger
						model: [{ id: "key", icon: "key" }, { id: "finger", icon: "finger" }, { id: "code", icon: "lock" }].filter(m => m.id !== "finger" || root.canFinger)
						VFlat {
							required property var modelData
							text: root.howNames[modelData.id]
							icon: modelData.icon
							on: root.how === modelData.id
							onClicked: { root.how = modelData.id; root.problem = ""; if (modelData.id === "code") newCode.take(); }
						}
					}
				}
				// key drive: which one
				Column {
					visible: root.how === "key"
					width: parent.width
					spacing: 4
					Text {
						visible: !root.keys.some(k => k.plugged)
						width: parent.width
						wrapMode: Text.Wrap
						text: root.keys.length ? "Plug in one of your key drives." : "You don't have a key drive yet: make one from any USB stick in Drive Manager."
						color: Theme.textDim
						font.pixelSize: 12
					}
					VFlat {
						visible: !root.keys.length
						text: "Open Drive Manager"
						icon: "disk"
						onClicked: Quickshell.execDetached(["qs", "-p", Quickshell.shellPath("DriveManager.qml")])
					}
					Repeater {
						model: root.keys.filter(k => k.plugged)
						VFlat {
							required property var modelData
							text: modelData.name
							icon: "key"
							on: root.keyId === modelData.id
							onClicked: root.keyId = modelData.id
						}
					}
					Text {
						width: parent.width
						wrapMode: Text.Wrap
						text: "Strong: without that drive, the files are only scrambled data, even to someone who copies your disk."
						color: Theme.textDim
						font.pixelSize: 11
					}
				}
				Text {
					visible: root.how === "finger"
					width: parent.width
					wrapMode: Text.Wrap
					text: "Strong: it opens only after the fingerprint reader knows you, and its secret is kept in your keyring, which your password locks."
					color: Theme.textDim
					font.pixelSize: 11
				}
				// code: low security, and it says so
				Field {
					id: newCode
					visible: root.how === "code"
					width: parent.width
					height: 38
					hint: "A code of 4 or more digits"
					icon: "lock"
					hidden: true
					onTextChanged: { const d = text.replace(/\D/g, "").slice(0, 12); if (d !== text) text = d; }
					onAccepted: root.makeIt()
				}
				Row {
					visible: root.how === "code"
					width: parent.width
					spacing: 6
					HelpDot {
						anchors.verticalCenter: parent.verticalCenter
						text: "A short code only has so many possibilities: someone who copied the vault off your computer could try every one of them. It's fine for keeping people who use your computer out of your files, but not for really important ones."
					}
					Text {
						width: parent.width - 30
						wrapMode: Text.Wrap
						text: "Low security: not for really important files. For those, use a key drive or your fingerprint."
						color: "#c9a7ff"
						font.pixelSize: 11
					}
				}
				PillButton {
					height: 34
					text: root.busy ? "Making it…" : root.files.length ? "Make it and lock them" : "Make it"
					icon: "lock"
					strong: true
					enabled: !root.busy && root.ready
					onClicked: root.makeIt()
				}
			}
			Text { visible: root.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.problem; color: Theme.warning; font.pixelSize: 12 }
			Item { width: 1; height: 2 }
		}
	}

	// ---------------------------------------------------------------- the recovery code, shown once
	property string recovery: ""
	property string recoveryFor: ""
	property string recoveryHow: ""
	FilesPopup {
		id: recoveryBox
		boxWidth: 360
		sticky: true // it can't be clicked away by mistake: only its button closes it, after a few seconds
		onClosed: root.recovery = "" // never kept
		property int wait: 0
		onVisibleChanged: if (visible) { wait = 5; countdown.restart(); }
		Timer { id: countdown; interval: 1000; repeat: true; onTriggered: if (--recoveryBox.wait <= 0) stop() }
		Column {
			x: 16
			y: 14
			width: 328
			spacing: 10
			Text { text: `${root.recoveryFor} is ready`; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Text {
				width: parent.width
				wrapMode: Text.Wrap
				text: "Write down this recovery code and keep it somewhere safe, away from your computer. It opens the vault if you "
					+ ({ key: "lose the key drive", finger: "the fingerprint reader stops working", code: "forget the code" }[root.recoveryHow] ?? "can't open it otherwise") + ". It's shown only now."
				color: Theme.textDim
				font.pixelSize: 12
			}
			Rectangle {
				width: parent.width
				height: codeText.height + 20
				radius: 10
				color: Qt.alpha(Theme.text, 0.06)
				Text {
					id: codeText
					x: 12
					y: 10
					width: parent.width - 24
					wrapMode: Text.WrapAnywhere
					text: root.recovery || "There's no recovery code for this one (gocryptfs-xray is missing)."
					color: Theme.text
					font { pixelSize: 14; family: "monospace" }
				}
			}
			Row {
				spacing: 8
				PillButton {
					height: 32
					text: recoveryBox.wait > 0 ? `Write it down first (${recoveryBox.wait})` : "I've written it down"
					strong: recoveryBox.wait <= 0
					opacity: recoveryBox.wait > 0 ? 0.6 : 1
					onClicked: if (recoveryBox.wait <= 0) recoveryBox.hide()
				}
			}
			Item { width: 1; height: 2 }
		}
	}
}
