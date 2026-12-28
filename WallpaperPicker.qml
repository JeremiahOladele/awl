import Quickshell
import QtQuick

// Cards side by side, the middle one is the wallpaper in use. An empty card at either end adds one.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	signal leaving // another window is about to open on top

	readonly property var cards: ["add-first", ...Array.from(Wallpapers.list, w => w.id), "add-last"]
	readonly property string here: cards[strip.currentIndex] ?? ""
	property bool adding: false
	property string renaming: "" // id of the card whose name is being typed

	Component.onDestruction: if (shown) Wallpapers.preloading = false
	onShownChanged: {
		Wallpapers.preloading = shown; // pictures loaded ahead while it's open
		if (!shown) return;
		Engine.check();
		adding = Wallpapers.note !== "";
		renaming = "";
		goTo(Wallpapers.current?.id ?? "add-last", false);
		rest.forceActiveFocus();
	}
	function goTo(id: string, smooth: bool): void {
		const at = Math.max(0, cards.indexOf(id));
		if (!smooth) strip.highlightMoveDuration = 0;
		strip.currentIndex = at;
		if (!smooth) {
			strip.positionViewAtIndex(at, ListView.Center);
			strip.highlightMoveDuration = Qt.binding(() => Theme.ms(260));
		}
	}
	function move(by: int): void {
		const to = Math.max(0, Math.min(cards.length - 1, strip.currentIndex + by));
		if (renaming) renaming = "";
		strip.currentIndex = to;
	}
	function openAdd(): void {
		Wallpapers.note = "";
		link.clear();
		adding = true;
		link.forceActiveFocus();
	}

	// The middle one is applied once it stays there for a moment.
	onHereChanged: if (shown) settle.restart()
	Timer { id: settle; interval: 90; onTriggered: if (root.shown) Wallpapers.use(root.here) }

	Connections {
		target: Wallpapers
		function onAdded(id) {
			root.adding = false;
			if (root.shown) Qt.callLater(root.goTo, id, true);
			rest.forceActiveFocus();
		}
	}

	Item { id: rest; focus: true } // has the keyboard while nothing is being typed
	Keys.onPressed: e => {
		e.accepted = true;
		if (renaming) return;
		if (e.key === Qt.Key_Escape) {
			if (!adding) return closed();
			Wallpapers.note = "";
			adding = false;
			rest.forceActiveFocus();
		}
		else if (adding) e.accepted = false;
		else if (e.key === Qt.Key_Left) move(-1);
		else if (e.key === Qt.Key_Right) move(1);
		else if (e.key === Qt.Key_Home) move(-cards.length);
		else if (e.key === Qt.Key_End) move(cards.length);
		else if (e.key === Qt.Key_F2 && Wallpapers.find(here)) renaming = here;
		else if (e.key === Qt.Key_Delete && Wallpapers.find(here)) Wallpapers.remove(here);
		else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) here.startsWith("add-") ? openAdd() : closed();
		else e.accepted = false;
	}

	ListView {
		id: strip
		anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12; bottom: hint.top; bottomMargin: 4 }
		readonly property real cell: 212
		orientation: ListView.Horizontal
		keyNavigationEnabled: false // the picker handles the keys itself
		clip: true
		opacity: root.adding ? 0 : 1
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }
		model: ScriptModel { values: root.cards }
		// Whatever is in the middle is the current one, however it got there.
		highlightRangeMode: ListView.StrictlyEnforceRange
		preferredHighlightBegin: (width - cell) / 2
		preferredHighlightEnd: (width + cell) / 2
		snapMode: ListView.SnapToItem
		highlightMoveDuration: Theme.ms(260)
		flickDeceleration: 3000
		cacheBuffer: 800

		delegate: Item {
			id: card
			required property string modelData
			required property int index
			readonly property var item: Wallpapers.find(modelData)
			readonly property bool current: ListView.isCurrentItem
			property real grow: current ? 1 : 0
			Behavior on grow { NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
			width: strip.cell
			height: strip.height
			z: current ? 1 : 0

			Rectangle {
				anchors.centerIn: parent
				width: 180 + 62 * card.grow
				height: 102 + 62 * card.grow
				radius: 12 + 8 * card.grow
				color: Qt.alpha(Theme.text, card.item ? 0.16 * card.grow : 0.08 + 0.08 * card.grow)
				border { width: 1; color: Qt.alpha(Theme.text, card.item ? 0.3 * card.grow : 0.25) }

				RoundedImage {
					id: picture
					visible: card.item !== null
					anchors { fill: parent; margins: 7 * card.grow; bottomMargin: 30 * card.grow }
					radius: 12 + 2 * card.grow
					source: card.item?.thumb ? "file://" + card.item.thumb : ""
					opacity: 0.6 + 0.4 * card.grow
				}
				Text { // still being prepared, or no longer there
					anchors.centerIn: picture
					visible: card.item !== null && !card.item.thumb
					text: card.item?.missing ? "File is gone" : "Loading…"
					color: Theme.textDim
					font.pixelSize: 12
				}
				Icon { // what moves
					anchors { right: picture.right; top: picture.top; margins: 7 }
					visible: card.item !== null && card.item.kind !== "image"
					name: "play"
					size: 16
					fill: Theme.text
				}

				Icon {
					anchors { centerIn: parent; verticalCenterOffset: -10 * card.grow }
					visible: card.item === null
					name: "plus"
					size: 30 + 8 * card.grow
				}
				Text {
					id: name
					visible: root.renaming !== card.modelData
					anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8 }
					horizontalAlignment: Text.AlignHCenter
					text: card.item ? card.item.name : "Add a wallpaper"
					textFormat: Text.PlainText
					elide: Text.ElideRight
					color: Theme.text
					opacity: card.grow
					font { pixelSize: 13; weight: Font.DemiBold }
				}
				TextInput {
					visible: root.renaming === card.modelData
					anchors.fill: name
					horizontalAlignment: Text.AlignHCenter
					color: Theme.text
					selectionColor: Qt.alpha(Theme.slider, 0.6)
					font: name.font
					clip: true
					onVisibleChanged: if (visible) {
						text = card.item.name;
						selectAll();
						forceActiveFocus();
					} else if (root.shown && !root.adding) rest.forceActiveFocus()
					// Nothing typed here may reach the picker, where Enter closes and Delete removes.
					Keys.priority: Keys.AfterItem
					Keys.onPressed: e => {
						e.accepted = true;
						if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) Wallpapers.rename(card.modelData, text);
						else if (e.key !== Qt.Key_Escape) return;
						root.renaming = "";
					}
				}
			}
			MouseArea {
				anchors.fill: parent
				cursorShape: Qt.PointingHandCursor
				enabled: root.renaming !== card.modelData
				onClicked: {
					root.renaming = "";
					const add = card.item === null;
					strip.currentIndex = card.index;
					if (add) root.openAdd();
				}
			}
		}
	}
	WheelHandler {
		enabled: !root.adding
		property real turned: 0
		acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
		orientation: Qt.Vertical
		onWheel: e => {
			turned += e.angleDelta.y || e.angleDelta.x;
			const notches = Math.trunc(turned / 120);
			if (!notches) return;
			turned -= notches * 120;
			root.move(-notches);
		}
	}

	Text {
		id: hint
		anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 10 }
		readonly property string kind: Wallpapers.find(root.here)?.film ? "video" : Wallpapers.find(root.here)?.kind ?? ""
		readonly property bool moving: !root.adding && (kind === "scene" || kind === "web")
		text: root.adding ? "Esc goes back"
			: moving && !Engine.available ? "This one moves, which needs one more program. For now you see its preview."
			: moving && Engine.trouble === Wallpapers.find(root.here)?.path ? "This one can't be played here, so you see its preview."
			: "Drag, scroll or ← → to browse · the middle one is applied · F2 renames · Delete removes"
		color: Theme.textDim
		font.pixelSize: 12
	}
	PillButton {
		anchors { left: hint.right; leftMargin: 14; verticalCenter: hint.verticalCenter }
		visible: hint.moving && !Engine.available
		implicitHeight: 30
		text: "Set it up"
		strong: true
		onClicked: {
			root.closed();
			Engine.setUp();
		}
	}

	// ---- Adding one ----
	Column {
		anchors { centerIn: parent; verticalCenterOffset: -8 }
		width: Math.min(560, parent.width - 60)
		spacing: 14
		opacity: root.adding ? 1 : 0
		visible: opacity > 0
		Behavior on opacity { NumberAnimation { duration: Theme.ms(180) } }

		Text {
			anchors.horizontalCenter: parent.horizontalCenter
			text: "Add a wallpaper"
			color: Theme.text
			font { pixelSize: 18; weight: Font.DemiBold }
		}
		PillButton {
			anchors.horizontalCenter: parent.horizontalCenter
			text: "Choose a file"
			icon: "picture"
			enabled: !Wallpapers.busy
			onClicked: {
				root.leaving();
				Wallpapers.chooseFile();
			}
		}
		Row {
			width: parent.width
			spacing: 8
			Rectangle {
				width: parent.width - go.width - parent.spacing
				height: 40
				radius: 20
				color: Qt.alpha(Theme.text, 0.09)
				border { width: 1; color: Qt.alpha(Theme.text, link.activeFocus ? 0.3 : 0.15) }
				TextInput {
					id: link
					anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
					verticalAlignment: TextInput.AlignVCenter
					color: Theme.text
					selectionColor: Qt.alpha(Theme.slider, 0.6)
					font.pixelSize: 14
					clip: true
					selectByMouse: true
					onAccepted: if (text.trim() && !Wallpapers.busy) Wallpapers.addLink(text.trim())
					Text {
						visible: link.text === ""
						anchors.verticalCenter: parent.verticalCenter
						text: "Or paste a Wallpaper Engine link"
						color: Theme.textDim
						font: link.font
					}
				}
			}
			PillButton { id: go; text: "Add"; enabled: link.text.trim() !== "" && !Wallpapers.busy; onClicked: link.accepted() }
		}
		Text {
			width: parent.width
			horizontalAlignment: Text.AlignHCenter
			wrapMode: Text.Wrap
			textFormat: Text.PlainText
			text: Wallpapers.busy ? "Looking…" : Wallpapers.note || " "
			color: Wallpapers.busy ? Theme.textDim : Theme.warning
			font.pixelSize: 13
		}
	}
}
