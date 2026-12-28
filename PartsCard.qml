import QtQuick

// Drive Manager's map of a disk (DriveManagerView.qml's `view`): its parts and the free space between
// them as a bar, then one row each. Picking one shows what can be done with it, as partitions.py's
// layout allows: remove, format, grow or shrink a part; make a part in free space, or add it to
// CachyOS. Steps that lose what's on a part take two clicks.
SettingCard {
	id: card
	required property var view
	readonly property var d: view.mapDisk
	readonly property var e: view.picked
	visible: d !== null
	title: "Parts and free space"
	about: d ? (d.table === "gpt" ? "GPT" : d.table === "dos" ? "MBR" : "No partition table") + " · " + view.size(d.size)
		+ (d.system ? " · the disk CachyOS runs from: every change asks for your password" : "") : ""
	help: "A disk is split into parts (partitions), each with its own format. Space no part uses is free: a new part can go there, or, on the disk CachyOS runs from, it can be added to CachyOS's own space. A part grows only into free space right after it. What CachyOS runs from and what starts the computer can't be removed or formatted."

	property real newSize: 0     // bytes, for a new part or a resize
	property string fs: "ext4"
	function pickIt(x: var): void {
		view.pick = view.pick === view.spot(x) ? "" : view.spot(x);
		view.editing = "";
		view.sure = "";
	}
	function startEdit(what: string): void {
		view.editing = what;
		fs = e.kind === "free" ? "ext4" : (["ext4", "btrfs", "exfat", "vfat", "ntfs"].includes(e.fs) ? e.fs : "ext4");
		newSize = e.size;
		nameBox.text = e.kind === "free" ? "" : e.label;
	}
	readonly property bool busy: view.doing !== ""
	readonly property string danger: !e || e.kind === "free" ? "" : ({
		windows: "Windows and every file in it go. Windows won't start any more.",
		"windows-boot": "Windows can't start without it. CachyOS starts from its own part, so it isn't touched.",
		"windows-reserved": "Only Windows uses it.",
		"windows-recovery": "Windows' repair tools go with it." })[e.role] ?? "Everything on it goes."

	Column {
		width: parent.width
		spacing: 12

		// the bar: each part as wide as its share of the disk (a sliver at least, to be clickable)
		Row {
			id: bar
			width: parent.width
			height: 38
			spacing: 3
			readonly property var map: card.d ? card.d.map : []
			readonly property real room: width - spacing * Math.max(0, map.length - 1)
			readonly property real thin: 10
			readonly property int thinCount: map.filter(x => x.size / (card.d?.size || 1) * room < thin).length
			readonly property real wideRoom: room - thinCount * thin
			readonly property real wideTotal: map.filter(x => x.size / (card.d?.size || 1) * room >= thin).reduce((a, x) => a + x.size, 0) || 1
			Repeater {
				model: bar.map
				Rectangle {
					id: seg
					required property var modelData
					readonly property bool small: modelData.size / (card.d?.size || 1) * bar.room < bar.thin
					readonly property bool on: card.view.pick === card.view.spot(modelData)
					width: small ? bar.thin : modelData.size / bar.wideTotal * bar.wideRoom
					height: bar.height
					radius: 8
					color: modelData.kind === "free" ? Qt.alpha(Theme.text, segHit.containsMouse ? 0.08 : 0.03) : Qt.alpha(card.view.roleColor(modelData), on ? 0.95 : segHit.containsMouse ? 0.75 : 0.55)
					border { width: modelData.kind === "free" || on ? 2 : 0; color: on ? Theme.text : Qt.alpha(Theme.text, 0.25) }
					Text {
						visible: parent.width > 70
						anchors { fill: parent; margins: 6 }
						verticalAlignment: Text.AlignVCenter
						elide: Text.ElideRight
						text: card.view.partName(seg.modelData) + "  " + card.view.size(seg.modelData.size)
						color: Theme.text
						font.pixelSize: 11
					}
					MouseArea { id: segHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.pickIt(seg.modelData) }
				}
			}
		}

		// one row each; the one picked opens with what can be done
		Repeater {
			model: card.d ? card.d.map : []
			Rectangle {
				id: row
				required property var modelData
				readonly property bool on: card.view.pick === card.view.spot(modelData)
				width: parent.width
				height: rowCol.height + 20
				radius: 14
				color: Qt.alpha(Theme.text, on ? 0.09 : rowHit.containsMouse ? 0.05 : 0.025)
				MouseArea { id: rowHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.pickIt(row.modelData) }
				Column {
					id: rowCol
					x: 14
					y: 10
					width: parent.width - 28
					spacing: 10
					Row {
						spacing: 10
						Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 12; height: 12; radius: 6; color: card.view.roleColor(row.modelData); border { width: row.modelData.kind === "free" ? 1 : 0; color: Theme.textDim } }
						Text { anchors.verticalCenter: parent.verticalCenter; text: card.view.partName(row.modelData); color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
						Text {
							anchors.verticalCenter: parent.verticalCenter
							text: [card.view.size(row.modelData.size), row.modelData.kind === "part" ? (row.modelData.fs || "not formatted") : "", card.view.roleWords(row.modelData),
								row.modelData.kind === "part" && row.modelData.used ? card.view.size(row.modelData.used) + " used" : ""].filter(x => x).join(" · ")
							color: Theme.textDim
							font.pixelSize: 12
						}
					}

					// ---- what can be done with the one picked
					Column {
						visible: row.on && card.view.editing === ""
						width: parent.width
						spacing: 8
						Text {
							visible: row.modelData.kind === "part" && row.modelData.why !== "" && !Object.values(row.modelData.can).some(v => v)
							text: "Nothing can be done with it here: " + row.modelData.why + "."
							color: Theme.textDim
							font.pixelSize: 12
						}
						Flow {
							width: parent.width
							spacing: 8
							PillButton {
								visible: row.modelData.kind === "free" && row.modelData.can.join
								height: 34; text: "Add to CachyOS"; icon: "plus"; strong: true; enabled: !card.busy
								onClicked: if (card.view.ask("join")) card.view.run("part-join", ["join", card.d.disk, String(row.modelData.start), String(row.modelData.size)], "partitions.py")
							}
							PillButton {
								visible: row.modelData.kind === "free" && row.modelData.can.new
								height: 34; text: "New part"; icon: "plus"; enabled: !card.busy
								onClicked: card.startEdit("new")
							}
							PillButton {
								visible: row.modelData.kind === "part" && (row.modelData.can.grow || row.modelData.can.shrink)
								height: 34; text: row.modelData.can.grow && row.modelData.can.shrink ? "Grow or shrink" : row.modelData.can.grow ? "Grow" : "Shrink"; enabled: !card.busy
								onClicked: card.startEdit("resize")
							}
							PillButton {
								visible: row.modelData.kind === "part" && row.modelData.can.format
								height: 34; text: "Format"; enabled: !card.busy
								onClicked: card.startEdit("format")
							}
							PillButton {
								visible: row.modelData.kind === "part" && row.modelData.can.delete
								height: 34
								text: card.view.sure === "delete" ? "Sure? " + card.danger : "Remove"
								icon: "trash"; tone: Theme.danger; enabled: !card.busy
								onClicked: if (card.view.ask("delete")) card.view.run("part-delete", ["delete", row.modelData.device], "partitions.py")
							}
						}
						Text {
							visible: row.modelData.kind === "free" && row.modelData.can.join
							width: parent.width
							wrapMode: Text.Wrap
							text: card.view.sure === "join" ? "Click again to add it. CachyOS keeps running; its space grows by " + card.view.size(row.modelData.size) + "."
								: "Add to CachyOS: a part is made here and joined to CachyOS's own space (btrfs), while it runs. Nothing on the disk moves, and the space can be used at once."
							color: card.view.sure === "join" ? Theme.text : Theme.textDim
							font.pixelSize: 12
						}
					}

					// ---- a new part, a format or a resize
					Column {
						visible: row.on && card.view.editing !== ""
						width: parent.width
						spacing: 10
						Row {
							visible: card.view.editing === "new" || card.view.editing === "resize"
							spacing: 12
							Text { anchors.verticalCenter: parent.verticalCenter; width: 60; text: "Size"; color: Theme.textDim; font.pixelSize: 13 }
							LineSlider {
								id: sizeSlider
								anchors.verticalCenter: parent.verticalCenter
								width: Math.min(360, rowCol.width - 200)
								height: 28
								readonly property real low: card.view.editing === "resize" ? row.modelData.shrinkTo ?? row.modelData.size : 16 * 1048576
								readonly property real high: card.view.editing === "resize" ? row.modelData.growTo ?? row.modelData.size : row.modelData.size
								value: high > low ? (card.newSize - low) / (high - low) : 1
								onMoved: v => card.newSize = Math.round(low + v * (high - low))
							}
							Text { anchors.verticalCenter: parent.verticalCenter; text: card.view.size(card.newSize); color: Theme.text; font.pixelSize: 13 }
						}
						Text {
							visible: card.view.editing === "resize"
							width: parent.width
							wrapMode: Text.Wrap
							text: (row.modelData.can?.grow ? "It can grow into the free space right after it. " : "")
								+ (row.modelData.can?.shrink ? "Made smaller, the space after it is freed for a new part; what's in it stays. " : "")
								+ (row.modelData.role === "system" ? "CachyOS keeps running while it grows." : "")
							color: Theme.textDim
							font.pixelSize: 12
						}
						Row {
							visible: card.view.editing === "new" || card.view.editing === "format"
							spacing: 10
							Text { anchors.verticalCenter: parent.verticalCenter; width: 60; text: "Name"; color: Theme.textDim; font.pixelSize: 13 }
							Field { id: nameBox; width: 240; height: 36; hint: "Files" }
						}
						Row {
							visible: card.view.editing === "new" || card.view.editing === "format"
							spacing: 8
							Text { anchors.verticalCenter: parent.verticalCenter; width: 62; text: "Format"; color: Theme.textDim; font.pixelSize: 13 }
							Repeater {
								model: ["ext4", "btrfs", "exfat", "vfat", "ntfs"]
								PillButton {
									required property string modelData
									height: 32
									text: card.view.fsInfo[modelData]?.name ?? modelData
									strong: card.fs === modelData
									onClicked: card.fs = modelData
								}
							}
						}
						Text {
							visible: card.view.editing === "new" || card.view.editing === "format"
							x: 70
							width: parent.width - 70
							wrapMode: Text.Wrap
							text: card.view.fsInfo[card.fs]?.about ?? ""
							color: Theme.textDim
							font.pixelSize: 12
						}
						Row {
							spacing: 8
							PillButton {
								height: 36
								text: card.view.editing === "new" ? "Make it"
									: card.view.editing === "resize" ? (card.newSize > row.modelData.size ? "Grow it" : card.newSize < row.modelData.size ? "Shrink it" : "Pick a size")
									: card.view.sure === "format" ? "Sure? " + card.danger : "Format it"
								strong: card.view.editing !== "format" // a format is red, not the main colour
								tone: card.view.editing === "format" ? Theme.danger : Theme.text
								enabled: !card.busy && !(card.view.editing === "resize" && Math.abs(card.newSize - row.modelData.size) < 1048576)
								onClicked: {
									const name = nameBox.text.trim() || "Files";
									if (card.view.editing === "new")
										card.view.run("part-new", ["new", card.d.disk, String(row.modelData.start), String(Math.round(card.newSize)), card.fs, name], "partitions.py");
									else if (card.view.editing === "resize")
										card.view.run("part-resize", ["resize", row.modelData.device, String(Math.round(card.newSize))], "partitions.py");
									else if (card.view.ask("format"))
										card.view.run("part-format", ["format", row.modelData.device, card.fs, name], "partitions.py");
								}
							}
							PillButton { height: 36; text: "Cancel"; enabled: !card.busy; onClicked: { card.view.editing = ""; card.view.sure = ""; } }
						}
					}
				}
			}
		}
	}
}
