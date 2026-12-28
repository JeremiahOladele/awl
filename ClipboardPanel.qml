import Quickshell
import Quickshell.Widgets
import QtQuick

// The start menu grown into the clipboard (Super+V; Clipboard.qml does the work): what was copied,
// then emoji, symbols and kaomoji. Picking one pastes it into the window that was in front.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	readonly property var c: Clipboard
	readonly property string q: query.text.trim().toLowerCase()
	property string hovered: ""   // the name of the emoji or symbol under the cursor

	onShownChanged: if (shown) {
		c.aim();
		c.loadPickers();
		query.clear();
		toneOpen = false;
		keyed = false;
		filter = "all";
		Qt.callLater(() => { query.forceActiveFocus(); resetViews(); });
	}
	Connections { target: root.c; function onTabChanged() { root.toneOpen = false; root.hovered = ""; Qt.callLater(root.resetViews); } }
	onQChanged: Qt.callLater(resetViews)
	function resetViews(): void {
		for (const v of [clipList, emojiGrid, symbolGrid, kaomojiGrid]) { v.currentIndex = 0; v.positionViewAtBeginning(); }
	}
	readonly property var view: [clipList, emojiGrid, symbolGrid, kaomojiGrid][c.tab]
	function pickCurrent(shift: bool): void {
		const i = view.currentIndex;
		if (c.tab === 0) { const it = shownItems[i]; if (it) c.use(it, shift); }
		else if (c.tab === 1) { const e = emojiList[i]; if (e) c.insert(c.toned(e), shift); }
		else if (c.tab === 2) { const s = symbolList[i]; if (s) c.insert(s.s, shift); }
		else { const k = kaomojiList[i]; if (k) c.insert(k.s, shift); }
	}

	Keys.onEscapePressed: { if (toneOpen) toneOpen = false; else root.closed(); }
	Keys.onPressed: e => {
		if (e.modifiers & Qt.ControlModifier && e.key >= Qt.Key_1 && e.key <= Qt.Key_4) { c.tab = e.key - Qt.Key_1; e.accepted = true; }
		else if (e.modifiers & Qt.ControlModifier && e.key === Qt.Key_Tab) { c.tab = (c.tab + 1) % 4; e.accepted = true; }
	}

	component Round: Rectangle {
		id: round
		property alias icon: drawn.name
		property alias iconSize: drawn.size
		property alias fill: drawn.fill
		signal clicked
		width: 32; height: 32; radius: width / 2
		color: Qt.alpha(Theme.text, hit.pressed ? 0.24 : hit.containsMouse ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 17 }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
	component Chip: Rectangle {
		id: chip
		property string text
		property bool picked: false
		signal clicked
		width: label.implicitWidth + 26
		height: 30
		radius: 15
		color: picked ? Qt.alpha(Theme.slider, 0.85) : Qt.alpha(Theme.text, tap.pressed ? 0.2 : tap.containsMouse ? 0.13 : 0.07)
		Behavior on color { ColorAnimation { duration: Theme.ms(140) } }
		Text { id: label; anchors.centerIn: parent; text: chip.text; color: chip.picked ? Theme.ink : Theme.text; font { pixelSize: 12; weight: Font.DemiBold } }
		MouseArea { id: tap; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: chip.clicked() }
	}
	// A row of groups to jump to, which follows the grid as it scrolls
	component Groups: ListView {
		id: groups
		property GridView grid
		property var starts: [] // [{ name, at }]
		readonly property int here: {
			if (!grid || !starts.length) return 0;
			const top = grid.indexAt(4, grid.contentY + 4);
			let n = 0;
			for (let i = 0; i < starts.length; i++) if (starts[i].at <= top) n = i;
			return n;
		}
		onHereChanged: positionViewAtIndex(here, ListView.Contain)
		height: 30
		orientation: ListView.Horizontal
		spacing: 6
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		model: starts
		delegate: Chip {
			required property var modelData
			required property int index
			text: modelData.name
			picked: index === groups.here
			onClicked: { groups.grid.positionViewAtIndex(modelData.at, GridView.Beginning); groups.grid.currentIndex = modelData.at; }
		}
	}

	// ---------------------------------------------------------------- top: back, the four tabs, close
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 14 }
		height: 34
		Round { anchors.verticalCenter: parent.verticalCenter; icon: "left"; onClicked: Ui.menuPage = "" }
		Rectangle {
			anchors.centerIn: parent
			width: tabRow.width + 8
			height: 34
			radius: 17
			color: Qt.alpha(Theme.text, 0.07)
			Rectangle {
				x: 4 + root.c.tab * 112
				y: 3
				width: 112; height: 28; radius: 14
				color: Qt.alpha(Theme.text, 0.16)
				Behavior on x { NumberAnimation { duration: Theme.ms(240); easing.type: Easing.OutCubic } }
			}
			Row {
				id: tabRow
				x: 4
				Repeater {
					model: [{ name: "Clipboard", icon: "copy" }, { name: "Emoji", glyph: "☺" }, { name: "Symbols", glyph: "Ω" }, { name: "Kaomoji", glyph: ";-)" }]
					Item {
						id: tabItem
						required property var modelData
						required property int index
						width: 112; height: 34
						Row {
							anchors.centerIn: parent
							spacing: 7
							opacity: root.c.tab === tabItem.index ? 1 : 0.7
							Icon { visible: !!tabItem.modelData.icon; name: tabItem.modelData.icon ?? ""; size: 15; anchors.verticalCenter: parent.verticalCenter }
							Text {
								visible: !!tabItem.modelData.glyph
								anchors.verticalCenter: parent.verticalCenter
								text: tabItem.modelData.glyph ?? ""
								color: Theme.text
								font { pixelSize: tabItem.modelData.glyph === ";-)" ? 11 : 15; weight: Font.Bold }
							}
							Text { text: tabItem.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						}
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.c.tab = tabItem.index; query.forceActiveFocus(); } }
					}
				}
			}
		}
		Round { anchors { right: parent.right; verticalCenter: parent.verticalCenter } icon: "close"; onClicked: root.closed() }
	}

	// ---------------------------------------------------------------- search, for whichever tab is open
	Rectangle {
		id: bar
		anchors { left: parent.left; right: parent.right; top: top.bottom; margins: 18; topMargin: 14 }
		height: 40
		radius: 20
		color: Qt.alpha(Theme.text, 0.08)
		border { width: 1; color: Qt.alpha(query.activeFocus ? Theme.slider : Theme.text, query.activeFocus ? 0.6 : 0.16) }
		Icon { id: glass; anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter } name: "search"; size: 16; color: Theme.textDim }
		TextInput {
			id: query
			anchors { left: glass.right; leftMargin: 10; right: toneButton.visible ? toneButton.left : parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
			color: Theme.text
			selectionColor: Qt.alpha(Theme.slider, 0.6)
			font.pixelSize: 14
			clip: true
			selectByMouse: true
			Text {
				visible: query.text === ""
				text: ["Search what you copied", "Search emoji", "Search symbols (euro, arrow, degree…)", "Search kaomoji (happy, shrug…)"][root.c.tab]
				color: Theme.textDim
				font: query.font
			}
			Keys.onEscapePressed: e => e.accepted = false
			Keys.onReturnPressed: e => root.pickCurrent(!!(e.modifiers & Qt.ShiftModifier))
			Keys.onEnterPressed: e => root.pickCurrent(!!(e.modifiers & Qt.ShiftModifier))
			Keys.onUpPressed: { root.keyed = true; root.c.tab === 0 ? clipList.decrementCurrentIndex() : root.view.moveCurrentIndexUp(); }
			Keys.onDownPressed: { root.keyed = true; root.c.tab === 0 ? clipList.incrementCurrentIndex() : root.view.moveCurrentIndexDown(); }
			Keys.onLeftPressed: e => { if (root.c.tab > 0 && query.text === "") { root.keyed = true; root.view.moveCurrentIndexLeft(); } else e.accepted = false; }
			Keys.onRightPressed: e => { if (root.c.tab > 0 && query.text === "") { root.keyed = true; root.view.moveCurrentIndexRight(); } else e.accepted = false; }
			Keys.onDeletePressed: e => { if (root.c.tab === 0 && query.text === "" && root.shownItems[clipList.currentIndex]) root.c.remove(root.shownItems[clipList.currentIndex]); else e.accepted = false; }
		}
		// Skin tone, for the emoji that have one
		Rectangle {
			id: toneButton
			visible: root.c.tab === 1
			anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
			width: 30; height: 30; radius: 15
			color: Qt.alpha(Theme.text, toneHit.containsMouse || root.toneOpen ? 0.14 : 0)
			Text { anchors.centerIn: parent; text: "✋" + root.c.tones[root.c.tone]; font { pixelSize: 17; family: "Noto Color Emoji" } }
			MouseArea { id: toneHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.toneOpen = !root.toneOpen }
		}
	}
	property bool toneOpen: false
	property bool keyed: false // the arrow keys have been used since it opened: show which one Enter picks

	Item {
		id: body
		anchors { left: parent.left; right: parent.right; top: bar.bottom; bottom: hint.top; leftMargin: 18; rightMargin: 18; topMargin: 12; bottomMargin: 8 }

		// ============================================================ what was copied
		Item {
			anchors.fill: parent
			visible: root.c.tab === 0

			Item {
				id: kinds
				width: parent.width
				height: 30
				Row {
					spacing: 6
					Repeater {
						model: root.filters.filter(f => f.key === "all" || root.c.items.some(i => (i.tags ?? []).includes(f.key)))
						Chip {
							required property var modelData
							text: modelData.name
							picked: root.filter === modelData.key
							onClicked: { root.filter = modelData.key; clipList.currentIndex = 0; query.forceActiveFocus(); }
						}
					}
				}
				Text {
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					visible: root.c.items.some(i => !i.pinned)
					text: "Clear all"
					color: clearHit.containsMouse ? Theme.text : Theme.textDim
					font.pixelSize: 12
					MouseArea { id: clearHit; anchors { fill: parent; margins: -6 } hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.c.clearAll() }
				}
			}

			ListView {
				id: clipList
				anchors { left: parent.left; right: parent.right; top: kinds.bottom; topMargin: 12; bottom: parent.bottom }
				clip: true
				spacing: 8
				boundsBehavior: Flickable.StopAtBounds
				highlightMoveDuration: Theme.ms(120)
				model: root.shownItems
				delegate: Rectangle {
					id: card
					required property var modelData
					required property int index
					readonly property var it: modelData
					readonly property bool current: ListView.isCurrentItem && (root.keyed || root.q !== "")
					width: clipList.width - 8
					height: Math.max(52, inner.height + 24)
					radius: 16
					color: Qt.alpha(Theme.text, hit.pressed ? 0.16 : hit.containsMouse || current ? 0.11 : 0.06)
					border { width: current ? 1 : 0; color: Qt.alpha(Theme.slider, 0.6) }
					Behavior on color { ColorAnimation { duration: Theme.ms(100) } }

					MouseArea {
						id: hit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: m => root.c.use(card.it, !!(m.modifiers & Qt.ShiftModifier))
					}
					Column {
						id: inner
						x: 14; y: 12
						width: parent.width - 28 - (actions.visible ? actions.width + 8 : 0)
						spacing: 6

						// text, links and colours
						Row {
							visible: card.it.kind === "text"
							width: parent.width
							spacing: 10
							Rectangle {
								id: swatch
								visible: (card.it.tags ?? []).includes("color")
								width: visible ? 22 : 0; height: 22; radius: 6
								color: visible ? card.it.text.trim() : "transparent"
								border { width: 1; color: Qt.alpha(Theme.text, 0.25) }
								anchors.verticalCenter: parent.verticalCenter
							}
							Icon {
								visible: (card.it.tags ?? []).includes("link")
								name: "link"; size: 16; color: Theme.slider
								anchors.verticalCenter: parent.verticalCenter
							}
							Text {
								width: parent.width - (swatch.visible ? 32 : 0) - ((card.it.tags ?? []).includes("link") ? 26 : 0)
								text: card.it.kind === "text" ? card.it.text.slice(0, 600) : ""
								textFormat: Text.PlainText
								wrapMode: Text.WrapAtWordBoundaryOrAnywhere
								maximumLineCount: 4
								elide: Text.ElideRight
								color: (card.it.tags ?? []).includes("link") ? Qt.lighter(Theme.slider, Theme.light ? 0.6 : 1.2) : Theme.text
								font.pixelSize: 13
							}
						}
						// a picture
						Image {
							visible: card.it.kind === "image"
							width: Math.min(parent.width, (card.it.w ?? 300) * height / Math.max(1, card.it.h ?? 200))
							height: visible ? Math.min(150, Math.max(40, (card.it.h ?? 150))) : 0
							source: visible ? root.c.blob(card.it) : ""
							sourceSize.height: 300
							fillMode: Image.PreserveAspectFit
							horizontalAlignment: Image.AlignLeft
							asynchronous: true
						}
						// files
						Row {
							visible: card.it.kind === "files"
							spacing: 8
							Repeater {
								model: card.it.kind === "files" ? card.it.files.slice(0, 5) : []
								FileThumb {
									required property var modelData
									width: 48; height: 48
									thumb: modelData.kind === "image" ? modelData.path : ""
									kind: ["image", "video", "audio", "folder"].includes(modelData.kind) ? modelData.kind : "other"
									ext: modelData.path.includes(".") ? modelData.path.slice(modelData.path.lastIndexOf(".") + 1) : ""
								}
							}
						}
						Text {
							visible: card.it.kind === "files"
							width: parent.width
							text: card.it.kind === "files" ? card.it.files.map(f => root.c.nameOf(f.path)).join(",  ") : ""
							textFormat: Text.PlainText
							elide: Text.ElideRight
							color: Theme.text
							font { pixelSize: 13; weight: Font.DemiBold }
						}
						Text {
							width: parent.width
							text: {
								const it = card.it, bits = [root.c.ago(it.time)];
								if (it.kind === "text") bits.push(it.lines > 1 ? `${it.lines} lines` : `${it.chars} characters`);
								if (it.kind === "image") { if (it.w) bits.push(`${it.w} × ${it.h}`); bits.push(Format.size(it.bytes)); }
								if (it.kind === "files") bits.push(it.files.length === 1 ? FilesLook.tilde(it.files[0].path.replace(/\/[^/]*$/, "")) : `${it.files.length} files`);
								return bits.join("  ·  ");
							}
							elide: Text.ElideRight
							color: Theme.textDim
							font.pixelSize: 11
						}
					}
					Row {
						id: actions
						anchors { right: parent.right; rightMargin: 8; top: parent.top; topMargin: 8 }
						visible: hit.containsMouse || card.it.pinned || card.current
						spacing: 2
						Round {
							width: 30; height: 30
							icon: "pin"; iconSize: 15
							fill: card.it.pinned ? Theme.text : "transparent"
							onClicked: root.c.pin(card.it)
						}
						Round {
							visible: hit.containsMouse || card.current
							width: 30; height: 30
							icon: "trash"; iconSize: 15
							onClicked: root.c.remove(card.it)
						}
					}
				}
			}
			Column {
				anchors.centerIn: clipList
				visible: clipList.count === 0
				spacing: 10
				width: Math.min(parent.width, 420)
				Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "copy"; size: 40; color: Theme.slider }
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					text: root.c.items.length ? "Nothing matches" : "Nothing copied yet"
					color: Theme.text
					font { pixelSize: 17; weight: Font.DemiBold }
				}
				Text {
					width: parent.width
					visible: !root.c.items.length
					horizontalAlignment: Text.AlignHCenter
					wrapMode: Text.WordWrap
					text: "Text, links, pictures and files you copy show up here. Pin the ones to keep; the rest go after a few hundred."
					color: Theme.textDim
					font.pixelSize: 13
				}
			}
		}

		// ============================================================ emoji
		Item {
			anchors.fill: parent
			visible: root.c.tab === 1
			Groups {
				id: emojiGroups
				anchors { left: parent.left; right: parent.right; top: parent.top }
				visible: root.q === ""
				grid: emojiGrid
				starts: root.emojiStarts
			}
			GridView {
				id: emojiGrid
				anchors { left: parent.left; right: parent.right; top: emojiGroups.visible ? emojiGroups.bottom : parent.top; topMargin: emojiGroups.visible ? 10 : 0; bottom: parent.bottom }
				readonly property int across: Math.max(1, Math.floor(width / 48))
				cellWidth: width / across
				cellHeight: 48
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: root.emojiList
				delegate: Rectangle {
					id: eCell
					required property var modelData
					required property int index
					width: emojiGrid.cellWidth; height: emojiGrid.cellHeight
					radius: 12
					color: Qt.alpha(Theme.text, eHit.pressed ? 0.2 : eHit.containsMouse || (eCell.GridView.isCurrentItem && (root.keyed || root.q)) ? 0.12 : 0)
					Text { anchors.centerIn: parent; text: root.c.toned(eCell.modelData); font { pixelSize: 27; family: "Noto Color Emoji" } }
					MouseArea {
						id: eHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onEntered: root.hovered = eCell.modelData.n
						onExited: if (root.hovered === eCell.modelData.n) root.hovered = ""
						onClicked: m => root.c.insert(root.c.toned(eCell.modelData), !!(m.modifiers & Qt.ShiftModifier))
					}
				}
			}
			Text { anchors.centerIn: emojiGrid; visible: emojiGrid.count === 0; text: "No emoji match"; color: Theme.textDim; font.pixelSize: 14 }
		}

		// ============================================================ symbols
		Item {
			anchors.fill: parent
			visible: root.c.tab === 2
			Groups {
				id: symbolGroups
				anchors { left: parent.left; right: parent.right; top: parent.top }
				visible: root.q === ""
				grid: symbolGrid
				starts: root.symbolStarts
			}
			GridView {
				id: symbolGrid
				anchors { left: parent.left; right: parent.right; top: symbolGroups.visible ? symbolGroups.bottom : parent.top; topMargin: symbolGroups.visible ? 10 : 0; bottom: parent.bottom }
				readonly property int across: Math.max(1, Math.floor(width / 48))
				cellWidth: width / across
				cellHeight: 48
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: root.symbolList
				delegate: Rectangle {
					id: sCell
					required property var modelData
					required property int index
					width: symbolGrid.cellWidth; height: symbolGrid.cellHeight
					radius: 12
					color: Qt.alpha(Theme.text, sHit.pressed ? 0.2 : sHit.containsMouse || (sCell.GridView.isCurrentItem && (root.keyed || root.q)) ? 0.12 : 0)
					Text { // long dashes and lines shrink to fit
						anchors.centerIn: parent
						width: parent.width - 8
						horizontalAlignment: Text.AlignHCenter
						text: sCell.modelData.s
						color: Theme.text
						font.pixelSize: 21
						fontSizeMode: Text.HorizontalFit
						minimumPixelSize: 8
					}
					MouseArea {
						id: sHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onEntered: root.hovered = sCell.modelData.n + "   " + sCell.modelData.u
						onExited: if (root.hovered.startsWith(sCell.modelData.n)) root.hovered = ""
						onClicked: m => root.c.insert(sCell.modelData.s, !!(m.modifiers & Qt.ShiftModifier))
					}
				}
			}
			Text { anchors.centerIn: symbolGrid; visible: symbolGrid.count === 0; text: "No symbols match"; color: Theme.textDim; font.pixelSize: 14 }
		}

		// ============================================================ kaomoji
		Item {
			anchors.fill: parent
			visible: root.c.tab === 3
			Groups {
				id: kaomojiGroups
				anchors { left: parent.left; right: parent.right; top: parent.top }
				visible: root.q === ""
				grid: kaomojiGrid
				starts: root.kaomojiStarts
			}
			GridView {
				id: kaomojiGrid
				anchors { left: parent.left; right: parent.right; top: kaomojiGroups.visible ? kaomojiGroups.bottom : parent.top; topMargin: kaomojiGroups.visible ? 10 : 0; bottom: parent.bottom }
				cellWidth: width / 3
				cellHeight: 46
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				model: root.kaomojiList
				delegate: Item {
					id: kCell
					required property var modelData
					required property int index
					width: kaomojiGrid.cellWidth; height: kaomojiGrid.cellHeight
					Rectangle {
						anchors { fill: parent; margins: 3 }
						radius: 12
						color: Qt.alpha(Theme.text, kHit.pressed ? 0.2 : kHit.containsMouse || (kCell.GridView.isCurrentItem && (root.keyed || root.q)) ? 0.13 : 0.05)
						Text {
							anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
							verticalAlignment: Text.AlignVCenter
							horizontalAlignment: Text.AlignHCenter
							text: kCell.modelData.s
							textFormat: Text.PlainText
							elide: Text.ElideRight
							color: Theme.text
							font.pixelSize: 14
						}
					}
					MouseArea {
						id: kHit
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: m => root.c.insert(kCell.modelData.s, !!(m.modifiers & Qt.ShiftModifier))
					}
				}
			}
			Text { anchors.centerIn: kaomojiGrid; visible: kaomojiGrid.count === 0; text: "No kaomoji match"; color: Theme.textDim; font.pixelSize: 14 }
		}
	}

	// ---------------------------------------------------------------- the line at the bottom: a name, or what a click does
	Text {
		id: hint
		anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 22; rightMargin: 22; bottomMargin: 12 }
		height: 18
		elide: Text.ElideRight
		color: Theme.textDim
		font.pixelSize: 12
		text: root.c.note ? root.c.note
			: root.hovered && root.c.tab > 0 ? root.hovered
			: !root.c.target ? "No window to paste into, so a click copies it"
			: root.c.tab === 0 ? "Click to paste  ·  Shift-click to copy only  ·  Delete removes it"
			: "Click to type it  ·  Shift-click to copy only"
	}

	// The skin tones, under the hand
	Rectangle {
		visible: root.toneOpen
		x: bar.x + bar.width - width
		y: bar.y + bar.height + 6
		width: toneRow.width + 12
		height: 46
		radius: 16
		color: Theme.deep
		border { width: 1; color: Qt.alpha(Theme.text, 0.15) }
		Row {
			id: toneRow
			anchors.centerIn: parent
			spacing: 2
			Repeater {
				model: 6
				Rectangle {
					required property int index
					width: 36; height: 36; radius: 12
					color: index === root.c.tone ? Qt.alpha(Theme.slider, 0.35) : Qt.alpha(Theme.text, oneHit.containsMouse ? 0.12 : 0)
					Text { anchors.centerIn: parent; text: "✋" + root.c.tones[parent.index]; font { pixelSize: 22; family: "Noto Color Emoji" } }
					MouseArea { id: oneHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.c.tone = parent.index; root.toneOpen = false; query.forceActiveFocus(); } }
				}
			}
		}
	}

	// ---------------------------------------------------------------- what each tab shows
	property string filter: "all"
	readonly property var filters: [
		{ key: "all", name: "All" }, { key: "text", name: "Text" }, { key: "link", name: "Links" }, { key: "image", name: "Pictures" },
		{ key: "video", name: "Video" }, { key: "audio", name: "Audio" }, { key: "files", name: "Files" }, { key: "color", name: "Colours" }
	]
	readonly property var shownItems: c.sorted.filter(i => (filter === "all" || (i.tags ?? []).includes(filter)) && (!q || matches(i)))
	function matches(i: var): bool {
		if (i.text && i.text.toLowerCase().includes(q)) return true;
		if (i.files && i.files.some(f => f.path.toLowerCase().includes(q))) return true;
		return i.kind === "image" && ("picture image screenshot").includes(q);
	}

	readonly property var emojiAll: c.emojiData?.emoji ?? []
	readonly property var emojiByChar: { const m = {}; for (const e of emojiAll) m[e.e] = e; return m; }
	readonly property var emojiRecent: c.recent.map(r => emojiByChar[c.untoned(r)]).filter(e => e)
	readonly property var emojiList: q ? emojiAll.filter(e => e.k.includes(q)) : emojiRecent.concat(emojiAll)
	readonly property var emojiStarts: {
		const cats = c.emojiData?.categories ?? [], short = ["Smileys", "People", "Animals", "Food", "Travel", "Activities", "Objects", "Symbols", "Flags"];
		const out = emojiRecent.length ? [{ name: "Recent", at: 0 }] : [];
		let at = emojiRecent.length, last = -1;
		for (const e of emojiAll) { if (e.c !== last) { out.push({ name: short[e.c] ?? cats[e.c], at: at }); last = e.c; } at++; }
		return out;
	}

	readonly property var symbolAll: { const out = []; for (const g of c.symbolData ?? []) for (const s of g.items) out.push(Object.assign({ g: g.name }, s)); return out; }
	readonly property var symbolBySign: { const m = {}; for (const s of symbolAll) if (!m[s.s]) m[s.s] = s; return m; }
	readonly property var symbolRecent: c.recent.filter(r => symbolBySign[r]).map(r => symbolBySign[r])
	readonly property var symbolList: q ? symbolAll.filter(s => s.n.toLowerCase().includes(q) || s.s === query.text.trim() || s.g.toLowerCase().includes(q))
		: symbolRecent.concat(symbolAll)
	readonly property var symbolStarts: {
		const out = symbolRecent.length ? [{ name: "Recent", at: 0 }] : [];
		let at = symbolRecent.length;
		for (const g of c.symbolData ?? []) { out.push({ name: g.name, at: at }); at += g.items.length; }
		return out;
	}

	readonly property var kaomojiAll: { const out = []; for (const g of c.kaomojiData ?? []) for (const s of g.items) out.push({ s: s, g: g.name }); return out; }
	readonly property var kaomojiRecent: { const known = new Set(kaomojiAll.map(k => k.s)); return c.recent.filter(r => known.has(r)).map(r => ({ s: r, g: "Recent" })); }
	readonly property var kaomojiList: q ? kaomojiAll.filter(k => k.g.toLowerCase().includes(q) || k.s.toLowerCase().includes(q)) : kaomojiRecent.concat(kaomojiAll)
	readonly property var kaomojiStarts: {
		const out = kaomojiRecent.length ? [{ name: "Recent", at: 0 }] : [];
		let at = kaomojiRecent.length;
		for (const g of c.kaomojiData ?? []) { out.push({ name: g.name, at: at }); at += g.items.length; }
		return out;
	}
}
