import Quickshell
import QtQuick

// The start menu grown into the calculator (Calc.qml does the sums): typed or clicked, the answer
// shows as you go. Enter keeps it and goes on from it. The rest of the screen stays usable, to read
// numbers off other windows.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	readonly property var c: Calc
	readonly property var live: c.sofar(input.text)
	property bool done: false    // Enter was pressed: a new number starts over, a sign goes on from it
	property string doneText: "" // the sum that gave it
	property string trouble: ""  // what is wrong, said once Enter was pressed on it
	property int back: -1        // Up and Down through the sums before
	property bool copied: false
	Timer { id: uncopied; interval: 1400; onTriggered: root.copied = false }

	onShownChanged: if (shown) {
		set(c.start || "");
		c.start = "";
		Qt.callLater(() => input.forceActiveFocus());
	}
	function set(text: string): void {
		input.text = text;
		input.cursorPosition = text.length;
		done = false;
		doneText = "";
		trouble = "";
		back = -1;
	}
	// A key of its own, or a button: put in at the cursor
	function put(text: string): void {
		input.forceActiveFocus();
		if (done && /^[\d.(√πe]|^[a-z]/.test(text)) set("");
		done = false;
		trouble = "";
		if (input.selectedText) input.remove(input.selectionStart, input.selectionEnd);
		input.insert(input.cursorPosition, text);
	}
	function rub(): void {
		input.forceActiveFocus();
		if (done) { set(""); return; }
		if (input.selectedText) input.remove(input.selectionStart, input.selectionEnd);
		else if (input.cursorPosition > 0) input.remove(input.cursorPosition - 1, input.cursorPosition);
	}
	function finish(): void {
		input.forceActiveFocus();
		const text = input.text.trim().replace(/\s*=$/, "");
		if (!text || done) return;
		const r = c.work(text);
		if (r.value === undefined) { trouble = r.error || ""; return; }
		c.keep(text, r.value);
		set(c.plain(r.value));
		done = true;
		doneText = text;
	}
	function copy(): void {
		if (live.value === undefined) return;
		c.copy(live.value);
		copied = true;
		uncopied.restart();
	}
	function recall(step: int): void {
		const n = Math.max(-1, Math.min(c.past.length - 1, back + step));
		if (n === back) return;
		set(n < 0 ? "" : c.past[n].text);
		back = n;
	}
	Keys.onEscapePressed: root.closed()

	component Round: Rectangle {
		id: round
		property alias icon: drawn.name
		property string tip: ""
		signal clicked
		width: 32; height: 32; radius: width / 2
		color: Qt.alpha(Theme.text, hit.pressed ? 0.24 : hit.containsMouse ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 17 }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
		Tip { visible: hit.containsMouse && round.tip !== ""; text: round.tip }
	}

	// ---------------------------------------------------------------- top: back, its name, close
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 14 }
		height: 34
		Round { anchors.verticalCenter: parent.verticalCenter; icon: "left"; onClicked: Ui.menuPage = "" }
		Row {
			anchors.centerIn: parent
			spacing: 8
			Icon { name: "calculator"; size: 17; anchors.verticalCenter: parent.verticalCenter }
			Text { text: "Calculator"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
		}
		Round { anchors { right: parent.right; verticalCenter: parent.verticalCenter } icon: "close"; onClicked: root.closed() }
	}

	Item {
		id: left
		anchors { left: parent.left; top: top.bottom; bottom: parent.bottom; margins: 20; topMargin: 12 }
		width: 450

		// ------------------------------------------------------------ the sum and its answer
		Rectangle {
			id: sheet
			width: parent.width
			height: 116
			radius: 18
			color: Qt.alpha(Theme.text, 0.06)
			border { width: 1; color: Qt.alpha(Theme.text, input.activeFocus ? 0.22 : 0.1) }
			MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }
			Text {
				anchors { left: parent.left; leftMargin: 18; right: parent.right; rightMargin: 18; top: parent.top; topMargin: 9 }
				horizontalAlignment: Text.AlignRight
				elide: Text.ElideLeft
				visible: root.done
				text: root.doneText + " ="
				textFormat: Text.PlainText
				color: Theme.textDim
				font.pixelSize: 12
			}
			TextInput {
				id: input
				anchors { left: parent.left; leftMargin: 18; right: parent.right; rightMargin: 18; top: parent.top; topMargin: 26 }
				focus: true
				clip: true
				color: Theme.text
				selectionColor: Qt.alpha(Theme.slider, 0.6)
				selectByMouse: true
				horizontalAlignment: TextInput.AlignRight
				font { pixelSize: 21; weight: Font.Medium }
				onTextEdited: { root.trouble = ""; root.back = -1; }
				Keys.onPressed: e => {
					const ctrl = e.modifiers & Qt.ControlModifier;
					if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.text === "=") root.finish();
					else if (e.key === Qt.Key_Up) root.recall(1);
					else if (e.key === Qt.Key_Down) root.recall(-1);
					else if (ctrl && e.key === Qt.Key_C && !selectedText) root.copy();
					else if (e.key === Qt.Key_Backspace && root.done) root.set("");
					else if (!ctrl && e.text === "*") root.put("×");
					else if (!ctrl && e.text === "/") root.put("÷");
					else if (!ctrl && e.text === "-") root.put("−");
					else if (!ctrl && root.done && e.text.length === 1 && e.text >= " ") root.put(e.text);
					else { if (root.done && ![Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta].includes(e.key) && !(ctrl && e.key === Qt.Key_C)) root.done = false; return; }
					e.accepted = true;
				}
				Text { anchors.right: parent.right; visible: input.text === ""; text: "Type a sum, like 18% of 240 or √2 × 5²"; color: Theme.textDim; font.pixelSize: 15 }
			}
			Text {
				id: answer
				anchors { left: parent.left; leftMargin: 18; right: copyIt.left; rightMargin: 10; bottom: parent.bottom; bottomMargin: 12 }
				horizontalAlignment: Text.AlignRight
				readonly property bool wrong: root.trouble !== "" && root.live.value === undefined
				readonly property bool told: !wrong && root.live.value === undefined && !root.live.open && !!root.live.error
				text: wrong ? root.trouble : root.live.value !== undefined ? "= " + root.c.pretty(root.live.value) : told ? root.live.error : ""
				textFormat: Text.PlainText
				color: wrong ? Theme.danger : told ? Theme.textDim : Theme.text
				opacity: root.live.open && root.live.value !== undefined ? 0.55 : 1
				fontSizeMode: Text.HorizontalFit
				minimumPixelSize: 13
				font { pixelSize: wrong || told ? 15 : 30; weight: wrong || told ? Font.Medium : Font.Bold }
			}
			Round {
				id: copyIt
				anchors { right: parent.right; rightMargin: 12; verticalCenter: answer.verticalCenter }
				visible: root.live.value !== undefined
				icon: root.copied ? "check" : "copy"
				tip: root.copied ? "Copied" : "Copy the answer"
				onClicked: root.copy()
			}
		}

		// ------------------------------------------------------------ the buttons
		Grid {
			id: pad
			anchors { left: parent.left; right: parent.right; top: sheet.bottom; topMargin: 12; bottom: parent.bottom }
			columns: 6
			spacing: 7
			readonly property real keyW: (width - spacing * 5) / 6
			readonly property real keyH: (height - spacing * 4) / 5
			Repeater {
				model: [
					{ t: "sin", p: "sin(" }, { t: "ln", p: "ln(" }, { t: "(" }, { t: ")" }, { t: "%" }, { t: "÷", op: 1 },
					{ t: "cos", p: "cos(" }, { t: "log", p: "log(" }, { t: "7", n: 1 }, { t: "8", n: 1 }, { t: "9", n: 1 }, { t: "×", op: 1 },
					{ t: "tan", p: "tan(" }, { t: "√" }, { t: "4", n: 1 }, { t: "5", n: 1 }, { t: "6", n: 1 }, { t: "−", op: 1 },
					{ t: "π" }, { t: "xʸ", p: "^" }, { t: "1", n: 1 }, { t: "2", n: 1 }, { t: "3", n: 1 }, { t: "+", op: 1 },
					{ t: "e" }, { t: "x!", p: "!" }, { t: "0", n: 1 }, { t: ".", n: 1 }, { t: "⌫", rub: 1 }, { t: "=", go: 1 }
				]
				Rectangle {
					id: key
					required property var modelData
					width: pad.keyW
					height: pad.keyH
					radius: 13
					color: modelData.go ? Qt.alpha(Theme.slider, press.pressed ? 1 : press.containsMouse ? 0.92 : 0.8)
						: Qt.alpha(modelData.op ? Theme.slider : Theme.text, (modelData.op ? 0.2 : modelData.n ? 0.12 : 0.055) + (press.pressed ? 0.16 : press.containsMouse ? 0.07 : 0))
					scale: press.pressed ? 0.95 : 1
					Behavior on scale { NumberAnimation { duration: Theme.ms(90) } }
					Behavior on color { ColorAnimation { duration: Theme.ms(110) } }
					Text { anchors.centerIn: parent; text: key.modelData.t; color: key.modelData.go ? Theme.ink : Theme.text; font { pixelSize: key.modelData.n || key.modelData.op || key.modelData.go ? 18 : 15; weight: Font.DemiBold } }
					MouseArea {
						id: press
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: key.modelData.go ? root.finish() : key.modelData.rub ? root.rub() : root.put(key.modelData.p ?? key.modelData.t)
						onPressAndHold: if (key.modelData.rub) root.set("")
					}
				}
			}
		}
	}

	// ---------------------------------------------------------------- the sums before
	Item {
		anchors { left: left.right; leftMargin: 18; right: parent.right; rightMargin: 20; top: left.top; bottom: left.bottom }
		Item {
			id: side
			width: parent.width
			height: 32
			Rectangle { // degrees or radians, for sin, cos and tan
				width: 104; height: 28; radius: 14
				anchors.verticalCenter: parent.verticalCenter
				color: Qt.alpha(Theme.text, 0.07)
				Rectangle {
					x: root.c.degrees ? 2 : 52; y: 2
					width: 50; height: 24; radius: 12
					color: Qt.alpha(Theme.text, 0.17)
					Behavior on x { NumberAnimation { duration: Theme.ms(180); easing.type: Easing.OutCubic } }
				}
				Row {
					x: 2
					Repeater {
						model: ["Deg", "Rad"]
						Text { required property string modelData; width: 50; height: 28; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter; text: modelData; color: Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
					}
				}
				MouseArea { id: turnHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.c.setDegrees(!root.c.degrees); input.forceActiveFocus(); } }
				Tip { visible: turnHit.containsMouse; text: "How sin, cos and tan read angles" }
			}
			Round { anchors { right: parent.right; verticalCenter: parent.verticalCenter } visible: root.c.past.length > 0; icon: "trash"; tip: "Clear the list"; onClicked: { root.c.forget(); input.forceActiveFocus(); } }
		}
		ListView {
			id: list
			anchors { left: parent.left; right: parent.right; top: side.bottom; topMargin: 8; bottom: parent.bottom }
			clip: true
			spacing: 4
			boundsBehavior: Flickable.StopAtBounds
			model: root.c.past
			delegate: Rectangle {
				id: line
				required property var modelData
				width: list.width
				height: 52
				radius: 12
				color: Qt.alpha(Theme.text, lineHit.containsMouse ? 0.1 : 0.035)
				Column {
					anchors { left: parent.left; right: parent.right; margins: 12; verticalCenter: parent.verticalCenter }
					spacing: 1
					Text { width: parent.width; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft; text: line.modelData.text; textFormat: Text.PlainText; color: Theme.textDim; font.pixelSize: 12 }
					Text { width: parent.width; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft; text: "= " + root.c.pretty(line.modelData.value); textFormat: Text.PlainText; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
				}
				MouseArea {
					id: lineHit
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					acceptedButtons: Qt.LeftButton | Qt.RightButton
					// its answer goes into the sum; the right button brings the whole sum back
					onClicked: m => m.button === Qt.RightButton ? root.set(line.modelData.text) : root.put(root.c.plain(line.modelData.value))
				}
				Tip { visible: lineHit.containsMouse; text: "Click: use the answer · right-click: the whole sum" }
			}
		}
		Text {
			visible: root.c.past.length === 0
			anchors.centerIn: list
			width: parent.width - 20
			horizontalAlignment: Text.AlignHCenter
			wrapMode: Text.Wrap
			text: "Your sums stay here.\nPress Enter to keep one, and ↑ to bring it back."
			color: Theme.textDim
			font.pixelSize: 13
		}
	}
}
