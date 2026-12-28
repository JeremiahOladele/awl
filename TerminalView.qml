import Quickshell
import Quickshell.Io
import QtQuick

AwlWindow {
	canSplit: true
	id: root
	title: "Terminal"

	// ---- What the engine (terminal/backend.py) last told us ----
	property var state_: ({ mode: "start", cwd: "root/", code: 0, prompt: "", note: "", program: "", row: 0, col: 0, cursor: true, appKeys: false })
	readonly property string mode: state_.mode
	readonly property bool atPrompt: mode === "prompt" || mode === "more"
	readonly property bool verifying: mode === "password" || mode === "finger"
	// Programs like htop and vim get the keyboard directly.
	readonly property bool direct: mode === "keys"

	property string ghost: ""   // the guessed rest of the word
	property int asked: 0
	property var past: []       // commands run in this window, for the up arrow
	property int pastAt: 0
	property string draft: ""

	readonly property string family: "MesloLGS Nerd Font Mono"
	readonly property int textSize: 14
	readonly property real cellW: metrics.advanceWidth("MMMMMMMMMMMMMMMMMMMM") / 20
	readonly property real cellH: Math.ceil(metrics.height)
	FontMetrics { id: metrics; font { family: root.family; pixelSize: root.textSize } }

	function tell(message: var): void {
		engine.write(JSON.stringify(message) + "\n");
	}

	Process {
		id: engine
		running: true
		stdinEnabled: true
		command: ["python3", Quickshell.shellPath("terminal/backend.py")]
		onStarted: root.measure()
		onExited: root.done()
		stdout: SplitParser { onRead: line => root.hear(JSON.parse(line)) }
	}

	function hear(m: var): void {
		if (m.t === "rows") {
			const stick = view.sticking;
			if (m.reset) { lines.clear(); root.selection = null; }
			if (m.trim) lines.remove(0, Math.min(m.trim, lines.count));
			const fresh = [];
			for (const [index, markup, plain, rich] of m.rows) {
				const line = { markup, plain, rich };
				if (index < lines.count) lines.set(index, line);
				else {
					while (lines.count + fresh.length < index) fresh.push({ markup: "", plain: "", rich: false });
					fresh.push(line);
				}
			}
			while (lines.count + fresh.length < m.total) fresh.push({ markup: "", plain: "", rich: false });
			if (fresh.length) lines.append(fresh);
			if (lines.count > m.total) lines.remove(m.total, lines.count - m.total);
			if (stick) view.toEnd();
		} else if (m.t === "state") {
			const before = mode;
			state_ = m;
			if (before !== m.mode) focusRight();
		} else if (m.t === "suggest") {
			if (m.n === asked && input.cursorPosition === input.length) ghost = m.v;
		} else if (m.t === "install") {
			if (m.started !== install?.started) hidden = false; // a new one shows again
			install = m;
		} else if (m.t === "exit") root.done();
	}

	// An install being followed (terminal/installs.py), shown in a panel on the right
	property var install: null
	property bool hidden: false
	readonly property bool panel: install !== null && !hidden
	property real now: Date.now() / 1000
	Timer { interval: 1000; repeat: true; running: root.panel && !root.install.ended; onTriggered: root.now = Date.now() / 1000 }
	function took(seconds: real): string {
		seconds = Math.max(0, Math.round(seconds));
		return seconds >= 60 ? `${Math.floor(seconds / 60)} min ${seconds % 60} s` : `${seconds} s`;
	}

	function focusRight(): void {
		if (direct) keys.forceActiveFocus();
		else if (!verifying) input.forceActiveFocus();
	}

	function measure(): void {
		const c = Math.floor(area.width / cellW), r = Math.floor(area.height / cellH);
		if (engine.running && c > 0 && r > 0) tell({ k: "size", c, r });
	}

	function submit(): void {
		const text = input.text;
		view.toEnd();
		if (atPrompt) {
			if (text.trim() !== "" && past[past.length - 1] !== text) past = past.concat([text]);
			pastAt = past.length;
			tell({ k: "run", v: text });
		} else tell({ k: "line", v: text });
		input.clear();
	}

	function browse(step: int): void {
		if (!atPrompt || past.length === 0) return;
		if (pastAt === past.length) draft = input.text;
		pastAt = Math.max(0, Math.min(past.length, pastAt + step));
		input.text = pastAt === past.length ? draft : past[pastAt];
	}

	function interrupt(): void {
		if (atPrompt) input.clear();
		else tell({ k: "keys", v: "\x03" });
	}

	// ---- Output ----
	ListModel { id: lines }
	// { r1, c1, r2, c2 } in reading order, or null
	property var selection: null

	function selectedText(): string {
		if (!selection) return "";
		const s = selection, out = [];
		for (let r = s.r1; r <= Math.min(s.r2, lines.count - 1); r++)
			out.push(lines.get(r).plain.slice(r === s.r1 ? s.c1 : 0, r === s.r2 ? s.c2 : undefined).replace(/\s+$/, ""));
		return out.join("\n");
	}

	Item {
		id: area
		anchors {
			left: parent.left; right: parent.right; top: parent.top; bottom: pill.top
			leftMargin: 24; rightMargin: root.panel ? 24 + board.width + 14 : 24; topMargin: 16; bottomMargin: 14
		}
		onWidthChanged: root.measure()
		onHeightChanged: root.measure()

		ListView {
			id: view
			// Output sits right above the text box and grows upwards until it fills the window.
			anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
			height: Math.min(Math.floor(parent.height / root.cellH), lines.count) * root.cellH
			property bool sticking: true
			function toEnd(): void {
				sticking = true;
				positionViewAtEnd();
			}
			onMovementEnded: sticking = atYEnd
			onContentYChanged: if (moving) sticking = atYEnd
			onHeightChanged: if (sticking) positionViewAtEnd()
			clip: true
			model: lines
			boundsBehavior: Flickable.StopAtBounds
			reuseItems: true

			delegate: Item {
				id: row
				required property int index
				required property string markup
				required property string plain
				required property bool rich
				width: view.width
				height: root.cellH
				readonly property var picked: {
					const s = root.selection;
					if (!s || index < s.r1 || index > s.r2) return null;
					const from = index === s.r1 ? s.c1 : 0;
					return [from, Math.max(from, index === s.r2 ? s.c2 : Math.max(plain.length, 1))];
				}
				Rectangle {
					visible: row.picked !== null
					x: (row.picked?.[0] ?? 0) * root.cellW
					width: ((row.picked?.[1] ?? 0) - (row.picked?.[0] ?? 0)) * root.cellW
					height: parent.height
					color: Qt.alpha("#7aa8ff", 0.4)
				}
				Text {
					text: row.markup
					// StyledText is much faster but can't colour backgrounds.
					textFormat: row.rich ? Text.RichText : Text.StyledText
					color: Theme.text
					font { family: root.family; pixelSize: root.textSize }
					wrapMode: Text.NoWrap
				}
			}

			// Cursor, while a program is running
			Rectangle {
				parent: view.contentItem
				visible: root.state_.cursor && (root.direct || root.mode === "running") && root.state_.row < lines.count + 1
				x: root.state_.col * root.cellW
				y: root.state_.row * root.cellH
				width: root.direct ? root.cellW : 2
				height: root.cellH
				color: Qt.alpha(Theme.text, 0.55)
			}

			MouseArea {
				parent: view.contentItem
				width: view.width
				height: Math.max(view.contentHeight, view.height)
				z: 2
				preventStealing: true
				cursorShape: Qt.IBeamCursor
				property var start
				function cell(m: var): var {
					return [Math.max(0, Math.min(lines.count - 1, Math.floor(m.y / root.cellH))), Math.max(0, Math.round(m.x / root.cellW))];
				}
				onPressed: m => {
					start = cell(m);
					root.selection = null;
				}
				onPositionChanged: m => {
					const a = start, b = cell(m);
					if (a[0] === b[0] && a[1] === b[1]) return root.selection = null;
					const [p, q] = a[0] < b[0] || (a[0] === b[0] && a[1] < b[1]) ? [a, b] : [b, a];
					root.selection = { r1: p[0], c1: p[1], r2: q[0], c2: q[1] };
				}
				onReleased: root.focusRight()
			}
		}
	}

	// ---- Keyboard for programs that want every key ----
	Item {
		id: keys
		readonly property var special: ({
			[Qt.Key_Up]: "A", [Qt.Key_Down]: "B", [Qt.Key_Right]: "C", [Qt.Key_Left]: "D", [Qt.Key_Home]: "H", [Qt.Key_End]: "F"
		})
		readonly property var tilde: ({
			[Qt.Key_Insert]: 2, [Qt.Key_Delete]: 3, [Qt.Key_PageUp]: 5, [Qt.Key_PageDown]: 6, [Qt.Key_F5]: 15, [Qt.Key_F6]: 17,
			[Qt.Key_F7]: 18, [Qt.Key_F8]: 19, [Qt.Key_F9]: 20, [Qt.Key_F10]: 21, [Qt.Key_F11]: 23, [Qt.Key_F12]: 24
		})
		function encode(e: var): string {
			const mods = (e.modifiers & Qt.ShiftModifier ? 1 : 0) + (e.modifiers & Qt.AltModifier ? 2 : 0) + (e.modifiers & Qt.ControlModifier ? 4 : 0);
			if (special[e.key])
				return mods ? `\x1b[1;${mods + 1}${special[e.key]}` : (root.state_.appKeys ? "\x1bO" : "\x1b[") + special[e.key];
			if (tilde[e.key]) return `\x1b[${tilde[e.key]}${mods ? ";" + (mods + 1) : ""}~`;
			if (e.key >= Qt.Key_F1 && e.key <= Qt.Key_F4) return "\x1bO" + "PQRS"[e.key - Qt.Key_F1];
			if (e.key === Qt.Key_Backtab) return "\x1b[Z";
			const alt = e.modifiers & Qt.AltModifier ? "\x1b" : "";
			if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) return alt + "\r";
			if (e.key === Qt.Key_Backspace) return alt + "\x7f";
			if (e.key === Qt.Key_Escape) return "\x1b";
			if (e.key === Qt.Key_Tab) return "\t";
			if (e.modifiers & Qt.ControlModifier) {
				if (e.key === Qt.Key_Space) return "\x00";
				if (e.key >= Qt.Key_At && e.key <= Qt.Key_Underscore) return alt + String.fromCharCode(e.key - 64);
			}
			return e.text ? alt + e.text : "";
		}
		Keys.onPressed: e => {
			e.accepted = true;
			if (root.shortcut(e)) return;
			const code = encode(e);
			if (code) root.tell({ k: "keys", v: code });
		}
	}

	// Shortcuts that work everywhere in the window
	function shortcut(e: var): bool {
		const ctrl = e.modifiers & Qt.ControlModifier, shift = e.modifiers & Qt.ShiftModifier;
		if (ctrl && shift && e.key === Qt.Key_C) {
			if (selection) Quickshell.clipboardText = selectedText();
			return true;
		}
		if (ctrl && shift && e.key === Qt.Key_V && direct) {
			tell({ k: "paste", v: Quickshell.clipboardText });
			return true;
		}
		if (shift && (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown)) {
			view.contentY = Math.max(view.originY, Math.min(view.originY + view.contentHeight - view.height,
				view.contentY + (e.key === Qt.Key_PageUp ? -1 : 1) * view.height * 0.9));
			view.sticking = view.atYEnd;
			return true;
		}
		return false;
	}

	// ---- What an install is doing ----
	Rectangle {
		id: board
		anchors { top: parent.top; topMargin: 12; bottom: pill.top; bottomMargin: 12; right: parent.right; rightMargin: root.panel ? 16 : -width - 20 }
		Behavior on anchors.rightMargin { NumberAnimation { duration: Theme.ms(260); easing.type: Easing.OutCubic } }
		width: 280
		radius: 22
		color: Qt.alpha(Theme.text, 0.07)
		visible: root.install !== null
		readonly property var job: root.install ?? ({})
		readonly property bool sure: (job.part ?? 0) > 0
		readonly property real spent: (job.ended ? (root.now > job.started ? root.now : job.started) : root.now) - (job.started ?? root.now)
		readonly property color tone: job.ended ? (job.ok ? Theme.good : Theme.warning) : job.waiting ? Theme.warning : Theme.slider

		Item {
			anchors.fill: parent
			anchors.margins: 18
			Column {
				id: top
				width: parent.width
				spacing: 3
				Text { text: (board.job.action ?? "") + (board.job.ended ? "" : "…"); color: Theme.textDim; font.pixelSize: 12 }
				Text {
					width: parent.width - 30
					text: board.job.what ?? ""
					elide: Text.ElideRight
					color: Theme.text
					font { pixelSize: 18; weight: Font.DemiBold }
				}
				Item { width: 1; height: 10 }
				// The whole run in one bar
				Rectangle {
					width: parent.width
					height: 10
					radius: 5
					color: Qt.alpha(Theme.text, 0.1)
					clip: true
					Rectangle {
						visible: board.sure || (board.job.ended ?? false)
						width: parent.width * (board.job.ended && board.job.ok ? 1 : board.job.part ?? 0)
						height: parent.height
						radius: 5
						color: board.tone
						Behavior on width { NumberAnimation { duration: Theme.ms(400); easing.type: Easing.OutCubic } }
						Behavior on color { ColorAnimation { duration: Theme.ms(200) } }
					}
					// No number to show yet (an install script, or a step that doesn't say): a piece that sweeps across
					Rectangle {
						id: sweep
						visible: !board.sure && !board.job.ended
						width: parent.width * 0.3
						height: parent.height
						radius: 5
						color: board.tone
						NumberAnimation on x {
							running: sweep.visible
							loops: Animation.Infinite
							from: -sweep.width
							to: sweep.parent.width
							duration: Theme.ms(1400)
							easing.type: Easing.InOutQuad
						}
					}
				}
				Item {
					width: parent.width
					height: 22
					Text { anchors.bottom: parent.bottom; text: board.job.phase ?? ""; color: board.job.waiting ? Theme.warning : Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
					Text { anchors { right: parent.right; bottom: parent.bottom } visible: board.sure || (board.job.ended ?? false); text: Math.floor((board.job.ended && board.job.ok ? 1 : board.job.part ?? 0) * 100) + "%"; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
				}
				Text {
					width: parent.width
					wrapMode: Text.Wrap
					text: board.job.waiting ? "Answer in the terminal to go on." : board.job.detail ?? ""
					color: Theme.textDim
					font.pixelSize: 12
				}
				Text {
					visible: !board.sure && !board.job.ended && !board.job.waiting && board.spent > 8
					width: parent.width
					wrapMode: Text.Wrap
					text: "It doesn't say how far along it is, but it's still going."
					color: Theme.textDim
					font { pixelSize: 11; italic: true }
				}
				Text {
					visible: !board.job.ended && (board.job.item ?? "") !== ""
					width: parent.width
					elide: Text.ElideRight
					text: "Now: " + (board.job.item ?? "")
					color: Theme.text
					font.pixelSize: 12
				}
				Text {
					text: board.job.ended ? "" : "Running for " + root.took(board.spent)
						+ ((board.job.part ?? 0) > 0.08 && !board.job.waiting && board.spent > 4 ? ` · about ${root.took(board.spent * (1 - board.job.part) / board.job.part)} left` : "")
					color: Theme.textDim
					font.pixelSize: 11
				}
			}
			Rectangle { // close
				anchors { right: parent.right; top: parent.top; topMargin: -4 }
				width: 26
				height: 26
				radius: 13
				color: Qt.alpha(Theme.text, shut.containsMouse ? 0.16 : 0)
				Icon { anchors.centerIn: parent; name: "close"; size: 14 }
				MouseArea { id: shut; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.hidden = true }
			}
			// Every package in the run
			Text {
				id: listTitle
				anchors { top: top.bottom; topMargin: 16 }
				visible: (board.job.items ?? []).length > 0
				text: `${board.job.list ?? "Packages"} · ${(board.job.items ?? []).filter(i => i.state === "done").length} of ${(board.job.items ?? []).length} done`
				color: Theme.textDim
				font.pixelSize: 12
			}
			ListView {
				anchors { top: listTitle.bottom; topMargin: 8; bottom: parent.bottom; left: parent.left; right: parent.right }
				clip: true
				model: board.job.items ?? []
				boundsBehavior: Flickable.StopAtBounds
				delegate: Item {
					required property var modelData
					width: ListView.view.width
					height: 26
					Rectangle {
						id: blip
						anchors.verticalCenter: parent.verticalCenter
						width: 8
						height: 8
						radius: 4
						color: modelData.state === "done" ? Theme.good : modelData.state === "now" ? Theme.slider : Qt.alpha(Theme.text, 0.25)
						property real pulse: 1
						opacity: modelData.state === "now" ? pulse : 1
						SequentialAnimation on pulse {
							running: modelData.state === "now"
							loops: Animation.Infinite
							NumberAnimation { to: 0.3; duration: 500 }
							NumberAnimation { to: 1; duration: 500 }
						}
					}
					Text {
						anchors { left: blip.right; leftMargin: 10; right: parent.right; verticalCenter: parent.verticalCenter }
						text: modelData.name
						elide: Text.ElideRight
						color: modelData.state === "wait" ? Theme.textDim : Theme.text
						font.pixelSize: 12
					}
				}
			}
		}
	}

	// ---- Text box ----
	Rectangle {
		id: pill
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
		height: 46
		radius: height / 2
		color: Qt.alpha(Theme.text, 0.09)
		border { width: 1; color: Qt.alpha(Theme.text, input.activeFocus ? 0.28 : 0.12) }
		Behavior on border.color { ColorAnimation { duration: Theme.ms(150) } }

		MouseArea {
			anchors.fill: parent
			cursorShape: Qt.IBeamCursor
			onClicked: root.focusRight()
		}

		Row {
			id: label
			anchors { left: parent.left; leftMargin: 20; verticalCenter: parent.verticalCenter }
			Text {
				// Red when the last command failed
				text: "> "
				color: root.state_.code === 0 || !root.atPrompt ? Theme.good : Theme.danger
				font { family: root.family; pixelSize: root.textSize; bold: true }
			}
			Text {
				text: root.direct ? `keys go to ${root.state_.program || "the program"}`
					: root.mode === "more" ? "… " : root.atPrompt || root.mode === "start" ? root.state_.cwd + " : " : "input : "
				textFormat: Text.PlainText
				color: Theme.textDim
				font { family: root.family; pixelSize: root.textSize }
				elide: Text.ElideLeft
				width: Math.min(implicitWidth, pill.width * 0.5)
			}
		}

		TextInput {
			id: input
			anchors { left: label.right; right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
			visible: !root.direct
			enabled: !root.verifying
			focus: true
			clip: true
			color: Theme.text
			selectionColor: Qt.alpha("#7aa8ff", 0.5)
			selectedTextColor: Theme.text
			selectByMouse: true
			font { family: root.family; pixelSize: root.textSize }

			onTextChanged: {
				// Keep the guess while you type along with it.
				const typed = text;
				root.ghost = root.ghost !== "" && typed === guessed.slice(0, typed.length) ? guessed.slice(typed.length) : "";
				guessed = typed + root.ghost;
				root.asked++;
				if (root.atPrompt && typed.trim() !== "") ask.restart();
				else ask.stop();
			}
			property string guessed: ""
			onCursorPositionChanged: if (cursorPosition !== length) root.ghost = ""
			Connections {
				target: root
				function onGhostChanged() { if (root.ghost) input.guessed = input.text + root.ghost; }
			}
			Timer {
				id: ask
				interval: 30
				onTriggered: root.tell({ k: "suggest", n: root.asked, v: input.text })
			}

			function takeGuess(): void {
				if (!root.ghost) return;
				const whole = text + root.ghost;
				root.ghost = "";
				text = whole + (/[\/=]$/.test(whole) ? "" : " ");
			}

			Keys.onPressed: e => {
				const ctrl = e.modifiers & Qt.ControlModifier;
				e.accepted = true;
				if (root.shortcut(e)) return;
				if (e.key === Qt.Key_Tab || (e.key === Qt.Key_Right && root.ghost && cursorPosition === length)) takeGuess();
				else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.submit();
				else if (e.key === Qt.Key_Up) root.browse(-1);
				else if (e.key === Qt.Key_Down) root.browse(1);
				else if (ctrl && e.key === Qt.Key_C && selectedText === "") {
					if (root.selection) {
						Quickshell.clipboardText = root.selectedText();
						root.selection = null;
					} else root.interrupt();
				} else if (ctrl && e.key === Qt.Key_D && text === "") {
					if (root.atPrompt) root.done();
					else root.tell({ k: "keys", v: "\x04" });
				} else if (ctrl && e.key === Qt.Key_Z && !root.atPrompt) root.tell({ k: "keys", v: "\x1a" });
				else if (ctrl && e.key === Qt.Key_L) root.tell({ k: "clear" });
				else e.accepted = false;
			}

			Text {
				x: input.cursorRectangle.x
				anchors.verticalCenter: parent.verticalCenter
				visible: root.ghost !== "" && input.cursorPosition === input.length
				text: root.ghost
				textFormat: Text.PlainText
				color: Qt.alpha(Theme.text, 0.38)
				font: input.font
			}
		}
	}

	VerifyCard {
		parent: root // over the title too
		anchors.fill: parent
		open: root.verifying
		finger: root.mode === "finger"
		program: root.state_.program
		prompt: root.state_.prompt
		note: root.state_.note
		onAnswered: secret => root.tell({ k: "line", v: secret })
		onCancelled: root.tell({ k: "keys", v: "\x03" })
		onOpenChanged: if (!open) root.focusRight()
	}
}
