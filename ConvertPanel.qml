import Quickshell
import QtQuick

// The start menu grown into the converter (Convert.qml does the work): files, units and money.
// Like the compressor, the rest of the screen stays usable while it is open, so a file can be
// dragged in from Files Plus.
FocusScope {
	id: root
	property bool shown: false
	signal closed
	readonly property var c: Convert

	function focusTab(): void {
		if (c.tab === 1) unitEx.input.forceActiveFocus();
		else if (c.tab === 2) { moneyEx.input.forceActiveFocus(); c.freshen(false); }
		else keys.forceActiveFocus();
	}
	onShownChanged: if (shown) { choice.close(); Qt.callLater(focusTab); }
	Connections { target: root.c; function onTabChanged() { choice.close(); if (root.shown) Qt.callLater(root.focusTab); } }

	Keys.onEscapePressed: { if (choice.open) choice.close(); else root.closed(); }
	Keys.onPressed: e => {
		if (e.modifiers & Qt.ControlModifier && e.key >= Qt.Key_1 && e.key <= Qt.Key_3) { root.c.tab = e.key - Qt.Key_1; e.accepted = true; }
		else if (e.modifiers & Qt.ControlModifier && e.key === Qt.Key_Tab) { root.c.tab = (root.c.tab + 1) % 3; e.accepted = true; }
	}
	Item {
		id: keys
		focus: true
		Keys.onReturnPressed: if (root.c.result) root.c.copy(); else root.c.convert()
	}

	// Drop a file anywhere on it
	DropArea {
		id: drop
		anchors.fill: parent
		enabled: !root.c.working
		onEntered: drag => drag.accept(Qt.CopyAction)
		onDropped: drop => {
			const url = (drop.urls ?? []).map(u => String(u)).find(u => u.startsWith("file://"));
			if (url) { drop.accept(Qt.CopyAction); root.c.open(decodeURIComponent(url)); }
		}
	}

	component Round: Rectangle {
		id: round
		property alias icon: drawn.name
		property alias iconSize: drawn.size
		signal clicked
		width: 32; height: 32; radius: width / 2
		color: Qt.alpha(Theme.text, hit.pressed ? 0.24 : hit.containsMouse ? 0.14 : 0)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Icon { id: drawn; anchors.centerIn: parent; size: 17 }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: round.clicked() }
	}
	// A small rounded button that can be picked (the kinds of unit, the file types)
	component Chip: Rectangle {
		id: chip
		property string text
		property string sub: ""
		property string icon: ""
		property bool picked: false
		signal clicked
		implicitWidth: Math.max(sub ? 92 : 0, line.implicitWidth + 28)
		implicitHeight: sub ? 52 : 34
		radius: sub ? 14 : 17
		color: picked ? Qt.alpha(Theme.slider, 0.85) : Qt.alpha(Theme.text, tap.pressed ? 0.2 : tap.containsMouse ? 0.13 : 0.07)
		Behavior on color { ColorAnimation { duration: Theme.ms(140) } }
		Column {
			anchors.centerIn: parent
			spacing: 1
			Row {
				id: line
				anchors.horizontalCenter: parent.horizontalCenter
				spacing: 7
				Icon { visible: chip.icon !== ""; name: chip.icon; size: 15; color: chip.picked ? Theme.ink : Theme.text; anchors.verticalCenter: parent.verticalCenter }
				Text { text: chip.text; color: chip.picked ? Theme.ink : Theme.text; font { pixelSize: chip.sub ? 15 : 13; weight: Font.DemiBold } }
			}
			Text {
				visible: chip.sub !== ""
				anchors.horizontalCenter: parent.horizontalCenter
				text: chip.sub
				color: chip.picked ? Qt.alpha(Theme.ink, 0.75) : Theme.textDim
				font.pixelSize: 10
			}
		}
		MouseArea { id: tap; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: chip.clicked() }
	}
	// What a unit or currency is: opens the list to pick another
	component Picker: Rectangle {
		id: pk
		property string text
		property string sub: ""
		signal clicked
		height: 38
		radius: 12
		color: Qt.alpha(Theme.text, pt.pressed ? 0.2 : pt.containsMouse || (choice.open && choice.from === pk) ? 0.14 : 0.08)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Text {
			anchors { left: parent.left; leftMargin: 14; right: arrow.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
			text: pk.text + (pk.sub ? `  <font color="${Theme.textDim}">${pk.sub}</font>` : "")
			textFormat: Text.StyledText
			color: Theme.text
			elide: Text.ElideRight
			font.pixelSize: 13
		}
		Icon { id: arrow; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } name: "updown"; size: 14; color: Theme.textDim }
		MouseArea { id: pt; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pk.clicked() }
	}
	// An amount in, its value out: the same for units and money
	component Exchange: Item {
		id: ex
		property alias input: entry
		property alias amount: entry.text
		property string result
		property string fromText; property string fromSub
		property string toText; property string toSub
		property bool ok: true
		signal pickFrom(Item at)
		signal pickTo(Item at)
		signal swap
		signal copyResult
		height: 132
		Rectangle {
			id: left
			width: (parent.width - 56) / 2
			height: parent.height
			radius: 20
			color: Qt.alpha(Theme.text, 0.07)
			border { width: entry.activeFocus ? 1 : 0; color: Qt.alpha(Theme.slider, 0.7) }
			TextInput {
				id: entry
				anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 18 }
				color: Theme.text
				selectionColor: Qt.alpha(Theme.slider, 0.6)
				font { pixelSize: 30; weight: Font.DemiBold }
				clip: true
				selectByMouse: true
				Keys.onEscapePressed: e => e.accepted = false
				Text { visible: entry.text === ""; text: "0"; color: Theme.textDim; font: entry.font }
				MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; acceptedButtons: Qt.NoButton }
			}
			Picker {
				id: fromPick
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
				text: ex.fromText; sub: ex.fromSub
				onClicked: ex.pickFrom(fromPick)
			}
		}
		Round {
			anchors.centerIn: parent
			width: 40; height: 40
			icon: "convert"; iconSize: 19
			color: Qt.alpha(Theme.text, 0.1)
			onClicked: ex.swap()
		}
		Rectangle {
			anchors.right: parent.right
			width: left.width
			height: parent.height
			radius: 20
			color: Qt.alpha(Theme.slider, 0.16)
			Text {
				id: out
				anchors { left: parent.left; right: copyIt.left; top: parent.top; margins: 16; topMargin: 18; rightMargin: 6 }
				text: ex.result
				color: ex.ok ? Theme.text : Theme.textDim
				elide: Text.ElideRight
				font { pixelSize: 30; weight: Font.DemiBold }
				fontSizeMode: Text.HorizontalFit
				minimumPixelSize: 16
			}
			Round {
				id: copyIt
				anchors { right: parent.right; rightMargin: 10; top: parent.top; topMargin: 18 }
				icon: "copy"
				visible: ex.ok
				onClicked: ex.copyResult()
			}
			Picker {
				id: toPick
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
				text: ex.toText; sub: ex.toSub
				onClicked: ex.pickTo(toPick)
			}
		}
	}
	// A value in another unit or currency, in the "at a glance" grids: click to make it the one shown
	component Glance: Rectangle {
		id: gl
		property string value
		property string label
		property bool current: false
		signal clicked
		height: 40
		radius: 12
		color: current ? Qt.alpha(Theme.slider, 0.22) : Qt.alpha(Theme.text, gt.containsMouse ? 0.1 : 0.04)
		Behavior on color { ColorAnimation { duration: Theme.ms(120) } }
		Text {
			anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
			text: gl.value + `  <font color="${Theme.textDim}">${gl.label}</font>`
			textFormat: Text.StyledText
			color: Theme.text
			elide: Text.ElideRight
			font.pixelSize: 13
		}
		MouseArea { id: gt; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: gl.clicked() }
	}

	// ---------------------------------------------------------------- top: back, the three tabs, close
	Item {
		id: top
		anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 14 }
		height: 34
		Round { anchors.verticalCenter: parent.verticalCenter; icon: "left"; onClicked: Ui.menuPage = "" }
		Rectangle {
			id: tabs
			anchors.centerIn: parent
			width: tabRow.width + 8
			height: 34
			radius: 17
			color: Qt.alpha(Theme.text, 0.07)
			Rectangle { // under the current one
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
					model: [{ name: "Files", icon: "file" }, { name: "Units", icon: "ruler" }, { name: "Money", icon: "coin" }]
					Item {
						required property var modelData
						required property int index
						width: 112; height: 34
						Row {
							anchors.centerIn: parent
							spacing: 7
							opacity: root.c.tab === parent.index ? 1 : 0.7
							Icon { name: parent.parent.modelData.icon; size: 15; anchors.verticalCenter: parent.verticalCenter }
							Text { text: parent.parent.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						}
						MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.c.tab = parent.index }
					}
				}
			}
		}
		Round { anchors { right: parent.right; verticalCenter: parent.verticalCenter } icon: "close"; onClicked: root.closed() }
	}

	Item {
		id: body
		anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; margins: 20; topMargin: 16 }

		// ============================================================ files
		Item {
			anchors.fill: parent
			visible: root.c.tab === 0

			// nothing chosen yet
			Rectangle {
				visible: root.c.path === ""
				anchors.fill: parent
				radius: 20
				color: Qt.alpha(Theme.text, drop.containsDrag ? 0.12 : 0.05)
				border { width: 2; color: Qt.alpha(drop.containsDrag ? Theme.slider : Theme.text, drop.containsDrag ? 0.9 : 0.2) }
				Behavior on color { ColorAnimation { duration: Theme.ms(150) } }
				Column {
					anchors.centerIn: parent
					spacing: 14
					Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "convert"; size: 50; color: Theme.slider }
					Text {
						anchors.horizontalCenter: parent.horizontalCenter
						text: drop.containsDrag ? "Let go to convert it" : "Drop a file here"
						color: Theme.text
						font { pixelSize: 19; weight: Font.DemiBold }
					}
					Text {
						anchors.horizontalCenter: parent.horizontalCenter
						horizontalAlignment: Text.AlignHCenter
						text: "Pictures, SVG drawings, PDFs, videos and sound,\ninto PNG, JPEG, WebP, SVG, MP4, MP3 and more."
						color: Theme.textDim
						font.pixelSize: 13
					}
					Item { width: 1; height: 6 }
					PillButton { anchors.horizontalCenter: parent.horizontalCenter; text: "Choose a file"; icon: "file"; strong: true; onClicked: root.c.choose() }
				}
			}

			// a file chosen
			Item {
				visible: root.c.path !== ""
				anchors.fill: parent
				Rectangle {
					id: card
					width: parent.width
					height: 76
					radius: 18
					color: Qt.alpha(Theme.text, drop.containsDrag ? 0.14 : 0.07)
					border { width: drop.containsDrag ? 2 : 0; color: Theme.slider }
					Rectangle {
						id: thumb
						x: 10; anchors.verticalCenter: parent.verticalCenter
						width: 56; height: 56; radius: 12
						color: Qt.alpha(Theme.text, 0.08)
						clip: true
						Image {
							anchors.fill: parent
							visible: ["picture", "drawing"].includes(root.c.info?.kind)
							source: visible ? "file://" + root.c.path.split("/").map(encodeURIComponent).join("/") : ""
							sourceSize { width: 112; height: 112 }
							fillMode: Image.PreserveAspectCrop
							asynchronous: true
						}
						Icon {
							anchors.centerIn: parent
							visible: !["picture", "drawing"].includes(root.c.info?.kind)
							size: 26
							name: ({ video: "video", audio: "music", document: "file", note: "mic" })[root.c.info?.kind ?? ""] ?? "file"
						}
					}
					Column {
						anchors { left: thumb.right; leftMargin: 14; right: other.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
						spacing: 4
						Text { width: parent.width; text: drop.containsDrag ? "Let go to convert this instead" : root.c.name; elide: Text.ElideMiddle; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
						Text {
							width: parent.width
							elide: Text.ElideRight
							color: root.c.problem && !root.c.info?.targets?.length ? Theme.danger : Theme.textDim
							font.pixelSize: 12
							text: {
								const i = root.c.info;
								if (root.c.problem && !i?.targets?.length) return root.c.problem;
								if (!i) return "Looking at it…";
								const parts = [(i.ext ?? "").toUpperCase() + " " + ({ picture: "picture", drawing: "drawing", document: "document", video: "video", audio: "sound", note: "note" })[i.kind], Format.size(i.bytes)];
								if (i.memos) parts.push(i.memos + (i.memos === 1 ? " voice memo" : " voice memos"));
								if (i.pictures) parts.push(i.pictures + (i.pictures === 1 ? " picture" : " pictures"));
								if (i.w) parts.push(i.w + " × " + i.h);
								if (i.frames > 1) parts.push(i.frames + " frames");
								if (i.pages) parts.push(i.pages + (i.pages === 1 ? " page" : " pages"));
								if (i.seconds) parts.push(Math.floor(i.seconds / 60) + ":" + String(Math.floor(i.seconds % 60)).padStart(2, "0"));
								return parts.join("  ·  ");
							}
						}
					}
					PillButton {
						id: other
						anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
						height: 34
						text: "Another…"
						enabled: !root.c.working
						onClicked: root.c.choose()
					}
				}

				// What it can become, by group
				Column {
					id: types
					anchors { top: card.bottom; topMargin: 18; left: parent.left; right: parent.right }
					spacing: 12
					opacity: root.c.working ? 0.45 : 1
					enabled: !root.c.working
					Behavior on opacity { NumberAnimation { duration: Theme.ms(200) } }
					Text { visible: (root.c.info?.targets ?? []).length > 0; text: "Convert to"; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
					readonly property var groups: {
						const groups = [];
						for (const t of root.c.info?.targets ?? []) {
							let g = groups.find(x => x.name === t.group);
							if (!g) groups.push(g = { name: t.group, items: [] });
							g.items.push(t);
						}
						return groups;
					}
					Repeater {
						model: types.groups
						Column {
							required property var modelData
							width: types.width
							spacing: 6
							Text { text: parent.modelData.name; color: Theme.textDim; font.pixelSize: 11; visible: types.groups.length > 1 }
							Flow {
								width: parent.width
								spacing: 8
								Repeater {
									model: parent.parent.modelData.items
									Chip {
										required property var modelData
										text: modelData.label
										sub: modelData.short ?? ""
										picked: root.c.target === modelData.key
										onClicked: root.c.pick(modelData.key)
									}
								}
							}
						}
					}
				}

				// What comes out
				Rectangle {
					id: outcome
					anchors { left: parent.left; right: parent.right; top: types.bottom; topMargin: 20 }
					height: 64
					radius: 18
					visible: root.c.targetInfo !== null
					color: Qt.alpha(Theme.text, 0.07)
					Column {
						anchors { left: parent.left; leftMargin: 18; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
						spacing: 8
						Row {
							spacing: 10
							Text {
								id: big
								text: root.c.result ? Format.size(root.c.result.bytes) : (root.c.targetInfo?.label ?? "")
								color: Theme.text
								font { pixelSize: 20; weight: Font.DemiBold }
							}
							Text {
								anchors.baseline: big.baseline
								text: root.c.result ? `${root.c.resultName}  ·  was ${Format.size(root.c.info?.bytes ?? 0)}`
									: root.c.working ? "Converting…  " + Math.round(root.c.progress * 100) + "%" + (root.c.timeLeft ? "  ·  " + root.c.timeLeft : "")
									: root.c.targetInfo?.about ?? ""
								color: root.c.result ? Theme.good : Theme.textDim
								font.pixelSize: 13
							}
						}
						Item {
							visible: root.c.working
							width: parent.width; height: 6
							Rectangle { width: parent.width; height: 6; radius: 3; color: Qt.alpha(Theme.text, 0.12) }
							Rectangle {
								width: parent.width * root.c.progress; height: 6; radius: 3; color: Theme.slider
								Behavior on width { NumberAnimation { duration: Theme.ms(250) } }
							}
						}
					}
				}

				Item {
					id: actions
					anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
					height: 40
					Text {
						anchors { left: parent.left; right: buttons.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
						text: root.c.note || (root.c.info?.targets?.length ? root.c.problem : "") || (root.c.result ? "Ready: copy it or save it." : root.c.working ? "You can close this" : "")
						color: root.c.problem && !root.c.note ? Theme.danger : Theme.text
						elide: Text.ElideRight
						font.pixelSize: 13
					}
					Row {
						id: buttons
						anchors { right: parent.right; verticalCenter: parent.verticalCenter }
						spacing: 8
						PillButton { visible: root.c.working; text: "Stop"; icon: "stop"; onClicked: root.c.cancel() }
						PillButton {
							visible: !root.c.working && !root.c.result
							text: "Convert"; icon: "convert"; strong: true
							enabled: root.c.targetInfo !== null
							onClicked: root.c.convert()
						}
						PillButton { visible: root.c.result !== null; text: "Save…"; icon: "download"; onClicked: root.c.save() }
						PillButton { visible: root.c.result !== null; text: "Copy"; icon: "copy"; strong: true; onClicked: root.c.copy() }
					}
				}
			}
		}

		// ============================================================ units
		Item {
			anchors.fill: parent
			visible: root.c.tab === 1
			Flow {
				id: kinds
				width: parent.width
				spacing: 6
				Repeater {
					model: root.c.unitKinds
					Chip {
						required property var modelData
						required property int index
						text: modelData.name
						picked: root.c.unitKind === index
						onClicked: { root.c.pickKind(index); unitEx.input.forceActiveFocus(); }
					}
				}
			}
			Exchange {
				id: unitEx
				anchors { top: kinds.bottom; topMargin: 16; left: parent.left; right: parent.right }
				amount: root.c.unitAmount
				ok: isFinite(root.c.unitResult)
				result: root.c.show(root.c.unitResult, -1)
				fromText: root.c.unit(root.c.unitFrom).name; fromSub: root.c.unitFrom
				toText: root.c.unit(root.c.unitTo).name; toSub: root.c.unitTo
				Component.onCompleted: input.textEdited.connect(() => { root.c.unitAmount = input.text; root.c.remember(); })
				onPickFrom: at => choice.show(at, root.c.kind.units.map(u => ({ key: u.s, title: u.name, sub: u.s })), root.c.unitFrom, false,
					k => { root.c.unitFrom = k; root.c.remember(); })
				onPickTo: at => choice.show(at, root.c.kind.units.map(u => ({ key: u.s, title: u.name, sub: u.s })), root.c.unitTo, false,
					k => { root.c.unitTo = k; root.c.remember(); })
				onSwap: root.c.swapUnits()
				onCopyResult: root.c.copyText(String(parseFloat(root.c.unitResult.toPrecision(10))))
			}
			Connections { target: root.c; function onUnitAmountChanged() { if (unitEx.amount !== root.c.unitAmount) unitEx.amount = root.c.unitAmount; } }
			Text {
				id: everyTitle
				anchors { top: unitEx.bottom; topMargin: 18 }
				text: isFinite(root.c.unitValue) ? `${root.c.show(root.c.unitValue, -1)} ${root.c.unitFrom} is also` : "Type an amount"
				color: Theme.textDim
				font.pixelSize: 12
			}
			Grid {
				anchors { top: everyTitle.bottom; topMargin: 8; left: parent.left; right: parent.right }
				columns: 3
				spacing: 6
				Repeater {
					model: root.c.kind.units.filter(u => u.s !== root.c.unitFrom)
					Glance {
						required property var modelData
						width: (body.width - 12) / 3
						value: root.c.show(root.c.units(root.c.unitValue, root.c.unitFrom, modelData.s), -1)
						label: modelData.s
						current: modelData.s === root.c.unitTo
						onClicked: { root.c.unitTo = modelData.s; root.c.remember(); }
					}
				}
			}
			Text {
				anchors { bottom: parent.bottom; right: parent.right }
				text: root.c.note || "Sums work too: 12*3, 5/8, 2+2.5"
				color: root.c.note ? Theme.text : Theme.textDim
				font.pixelSize: 12
			}
		}

		// ============================================================ money
		Item {
			anchors.fill: parent
			visible: root.c.tab === 2
			Exchange {
				id: moneyEx
				anchors { top: parent.top; left: parent.left; right: parent.right }
				amount: root.c.moneyAmount
				ok: isFinite(root.c.moneyResult)
				result: !root.c.haveRates ? (root.c.fetching ? "…" : "—") : root.c.show(root.c.moneyResult, 2)
				fromText: root.c.money; fromSub: root.c.currencyName(root.c.money)
				toText: root.c.moneyTo; toSub: root.c.currencyName(root.c.moneyTo)
				Component.onCompleted: input.textEdited.connect(() => { root.c.moneyAmount = input.text; root.c.remember(); })
				onPickFrom: at => choice.show(at, root.c.currencies.map(k => ({ key: k, title: k, sub: root.c.currencyName(k) })), root.c.money, true,
					k => { root.c.money = k; root.c.remember(); })
				onPickTo: at => choice.show(at, root.c.currencies.map(k => ({ key: k, title: k, sub: root.c.currencyName(k) })), root.c.moneyTo, true,
					k => { root.c.moneyTo = k; root.c.remember(); })
				onSwap: root.c.swapMoney()
				onCopyResult: root.c.copyText(root.c.moneyResult.toFixed(2))
			}
			Text {
				id: rateLine
				anchors { top: moneyEx.bottom; topMargin: 12; left: parent.left; right: parent.right }
				horizontalAlignment: Text.AlignHCenter
				visible: root.c.haveRates && isFinite(root.c.exchange(1, root.c.money, root.c.moneyTo))
				text: `1 ${root.c.money} = ${root.c.show(root.c.exchange(1, root.c.money, root.c.moneyTo), 4)} ${root.c.moneyTo}    ·    1 ${root.c.moneyTo} = ${root.c.show(root.c.exchange(1, root.c.moneyTo, root.c.money), 4)} ${root.c.money}`
				color: Theme.textDim
				font.pixelSize: 12
			}
			Text {
				id: glanceTitle
				anchors { top: rateLine.bottom; topMargin: 16 }
				text: isFinite(root.c.moneyValue) ? `${root.c.show(root.c.moneyValue, 2)} ${root.c.money} is also` : "Type an amount"
				visible: root.c.haveRates
				color: Theme.textDim
				font.pixelSize: 12
			}
			Grid {
				anchors { top: glanceTitle.bottom; topMargin: 8; left: parent.left; right: parent.right }
				columns: 3
				spacing: 6
				visible: root.c.haveRates
				Repeater {
					model: root.c.popular.filter(k => k !== root.c.money && root.c.rates[k]).slice(0, 9)
					Glance {
						required property var modelData
						width: (body.width - 12) / 3
						value: root.c.show(root.c.exchange(root.c.moneyValue, root.c.money, modelData), 2)
						label: modelData
						current: modelData === root.c.moneyTo
						onClicked: { root.c.moneyTo = modelData; root.c.remember(); }
					}
				}
			}
			Column {
				anchors.centerIn: parent
				anchors.verticalCenterOffset: 60
				visible: !root.c.haveRates
				spacing: 10
				Text {
					anchors.horizontalCenter: parent.horizontalCenter
					text: root.c.fetching ? "Getting today's exchange rates…" : root.c.ratesProblem || "No exchange rates yet."
					color: Theme.text
					font.pixelSize: 14
				}
				PillButton { anchors.horizontalCenter: parent.horizontalCenter; visible: !root.c.fetching; text: "Try again"; icon: "restart"; onClicked: root.c.freshen(true) }
			}
			// Where the rates are from, and how old
			Item {
				anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
				height: 32
				visible: root.c.haveRates
				Text {
					anchors { left: parent.left; right: refresh.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
					elide: Text.ElideRight
					font.pixelSize: 12
					color: root.c.note ? Theme.text : root.c.ratesProblem ? Theme.warning : Theme.textDim
					text: {
						if (root.c.note) return root.c.note;
						if (root.c.fetching) return "Getting today's rates…";
						const when = new Date(root.c.ratesTime * 1000);
						const age = Qt.formatDateTime(when, Qt.formatDate(when, "yyyyMMdd") === Qt.formatDate(new Date(), "yyyyMMdd") ? "'today at' hh:mm" : "d MMM 'at' hh:mm");
						return (root.c.ratesProblem ? "Offline: using rates from " : "Rates from ") + age + "  ·  by " + root.c.ratesSource;
					}
				}
				Round { id: refresh; anchors { right: parent.right; verticalCenter: parent.verticalCenter } icon: "restart"; iconSize: 15; onClicked: root.c.freshen(true) }
			}
		}
	}

	// ---------------------------------------------------------------- the list a unit or currency is picked from
	MouseArea { // a click beside it closes it
		anchors.fill: parent
		visible: choice.open
		z: 9
		onClicked: choice.close()
	}
	Rectangle {
		id: choice
		property bool open: false
		property Item from: null
		property var items: []
		property string current: ""
		property bool searchable: false
		property var chosen: null
		readonly property var shownItems: {
			const q = search.text.trim().toLowerCase();
			return q ? items.filter(i => i.title.toLowerCase().includes(q) || (i.sub ?? "").toLowerCase().includes(q)) : items;
		}
		function show(at: Item, list: var, now: string, find: bool, then: var): void {
			if (open && from === at) { close(); return; }
			from = at; items = list; current = now; searchable = find; chosen = then;
			search.text = "";
			const p = at.mapToItem(root, 0, at.height + 6);
			width = Math.max(at.width, 260);
			x = Math.min(p.x, root.width - width - 12);
			height = Math.min(320, (find ? 50 : 8) + list.length * 38 + 8);
			y = p.y + height > root.height - 10 ? Math.max(10, at.mapToItem(root, 0, 0).y - height - 6) : p.y;
			open = true;
			const i = list.findIndex(x => x.key === now);
			view.currentIndex = i;
			view.positionViewAtIndex(Math.max(0, i), ListView.Center);
			if (find) search.forceActiveFocus(); else view.forceActiveFocus();
		}
		function close(): void { if (!open) return; open = false; Qt.callLater(root.focusTab); }
		function take(key: string): void { chosen?.(key); close(); }
		z: 10
		visible: opacity > 0
		opacity: open ? 1 : 0
		scale: open ? 1 : 0.97
		Behavior on opacity { NumberAnimation { duration: Theme.ms(130) } }
		Behavior on scale { NumberAnimation { duration: Theme.ms(130) } }
		radius: 14
		color: Theme.light ? "#f4f2fa" : "#26232f"
		border { width: 1; color: Qt.alpha(Theme.text, 0.14) }
		Field {
			id: search
			visible: choice.searchable
			anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
			height: 38
			icon: "search"
			hint: "Find a currency"
			Keys.forwardTo: [view]
			onAccepted: if (choice.shownItems.length) choice.take(choice.shownItems[Math.max(0, view.currentIndex)].key)
			onTextChanged: view.currentIndex = 0
		}
		ListView {
			id: view
			anchors { left: parent.left; right: parent.right; top: choice.searchable ? search.bottom : parent.top; bottom: parent.bottom; margins: 4; topMargin: choice.searchable ? 4 : 4 }
			clip: true
			model: choice.shownItems
			highlightMoveDuration: 0
			boundsBehavior: Flickable.StopAtBounds
			Keys.onReturnPressed: if (currentIndex >= 0) choice.take(choice.shownItems[currentIndex].key)
			Keys.onEscapePressed: choice.close()
			delegate: Rectangle {
				id: row
				required property var modelData
				required property int index
				width: view.width
				height: 38
				radius: 10
				color: modelData.key === choice.current ? Qt.alpha(Theme.slider, 0.3)
					: Qt.alpha(Theme.text, ra.containsMouse || view.currentIndex === index ? 0.1 : 0)
				Text {
					anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
					text: row.modelData.title + `  <font color="${Theme.textDim}">${row.modelData.sub ?? ""}</font>`
					textFormat: Text.StyledText
					color: Theme.text
					elide: Text.ElideRight
					font.pixelSize: 13
				}
				MouseArea { id: ra; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: choice.take(row.modelData.key) }
			}
		}
	}
}
