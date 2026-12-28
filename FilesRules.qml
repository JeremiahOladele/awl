import QtQuick

// Tagging rules: each one gives a tag to every file that fits, the ones there now and each new one
// as it arrives (a download, a saved picture). Below the rules, tags the smart engine suggests.
Item {
	id: root
	required property var app
	property var rules: []
	property var suggestions: []
	property var editing: null
	property int tag: 0
	property bool every: false
	property bool kinds: true
	property var preview: null
	function load(): void {
		app.backend.ask("rules", {}, m => {
			root.rules = m.rules ?? [];
			root.suggestions = m.suggestions ?? [];
			if (!root.editing && root.rules.length) root.edit(root.rules[0]);
		});
	}
	function edit(rule: var): void {
		editing = rule;
		nameField.text = rule.name ?? "";
		exts.text = (rule.exts ?? "").split(" ").filter(e => e).map(e => "." + e).join(" ");
		words.text = rule.words ?? "";
		folder.text = rule.folder ?? "";
		tag = rule.tag ?? 0;
		every = rule.every ?? false;
		kinds = rule.kinds ?? false;
		check();
	}
	function check(): void { checking.restart(); }
	Timer {
		id: checking
		interval: 250
		onTriggered: root.app.backend.ask("rule-preview", { tag: root.tag, exts: exts.text, words: words.text, folder: folder.text, every: root.every }, m => root.preview = m)
	}
	Component.onCompleted: load()
	Connections { target: root.app.backend; function onChanged() { root.load(); } }
	readonly property var tagNow: app.tagById[tag] ?? null

	// The rules
	Rectangle {
		id: listSide
		width: 430
		height: parent.height
		color: "transparent"
		Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: FilesLook.line }
		Flickable {
			id: ruleFlick
			anchors.fill: parent
			contentHeight: listColumn.height + 30
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			Column {
				id: listColumn
				x: 18; y: 18
				width: parent.width - 36
				spacing: 8
				Item {
					width: parent.width
					height: 36
					Text { anchors.verticalCenter: parent.verticalCenter; text: "Tagging rules"; color: Theme.text; font { pixelSize: 20; weight: Font.Bold } }
					PillButton { anchors { right: parent.right; verticalCenter: parent.verticalCenter } height: 34; text: "New rule"; icon: "plus"; strong: true
						onClicked: root.edit({ name: "", tag: root.app.tagData.tags[0]?.id ?? 0, exts: "", words: "", folder: "", kinds: false, every: false, enabled: true }) }
				}
				Text { width: parent.width; wrapMode: Text.Wrap; text: "Rules tag files by themselves: the ones you have now, and every new one as it arrives."; color: Theme.textDim; font.pixelSize: 12 }
				Item { width: 1; height: 4 }
				Repeater {
					model: root.rules
					Rectangle {
						id: ruleRow
						required property var modelData
						readonly property bool current: root.editing?.id === modelData.id
						width: listColumn.width
						height: 60
						radius: 12
						color: Qt.alpha(Theme.text, current ? 0.1 : hit.containsMouse ? 0.05 : 0)
						border { width: current ? 1 : 0; color: Theme.slider }
						MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.edit(ruleRow.modelData) }
						Rectangle { x: 14; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: ruleRow.modelData.color }
						Column {
							x: 36
							anchors.verticalCenter: parent.verticalCenter
							width: parent.width - 36 - 70
							spacing: 2
							Text { width: parent.width; elide: Text.ElideRight; text: ruleRow.modelData.name; color: Theme.text; font { pixelSize: 13; weight: Font.DemiBold } }
							Text { width: parent.width; elide: Text.ElideRight; text: ruleRow.modelData.when; color: Theme.textDim; font.pixelSize: 12 }
						}
						Toggle {
							anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
							on: ruleRow.modelData.enabled
							onToggled: on => root.app.backend.ask("rule-save", Object.assign({}, ruleRow.modelData, { rule: ruleRow.modelData.id, enabled: on }), () => root.load())
						}
					}
				}
				Text { visible: root.suggestions.length > 0; topPadding: 14; text: "SUGGESTED BY THE SMART ENGINE"; color: Theme.textDim; font { pixelSize: 11; weight: Font.DemiBold; letterSpacing: 0.8 } }
				Repeater {
					model: root.suggestions
					FilesSuggestion { required property var modelData; app: root.app; item: modelData; yes: modelData.data?.group ? (modelData.body.startsWith("Put") ? "Put them in" : "Make the group") : "Make the tag"; onAnswered: root.load() }
				}
			}
		}
	}

	FilesScrollBar { flick: ruleFlick; anchors { right: listSide.right; rightMargin: 3; top: listSide.top; bottom: listSide.bottom; topMargin: 6; bottomMargin: 6 } }

	// Changing one
	FilesScrollBar { flick: formFlick; anchors { right: parent.right; rightMargin: 3; top: parent.top; bottom: parent.bottom; topMargin: 6; bottomMargin: 6 } }
	Flickable {
		id: formFlick
		anchors { left: listSide.right; right: parent.right; top: parent.top; bottom: parent.bottom }
		contentHeight: form.height + 40
		clip: true
		boundsBehavior: Flickable.StopAtBounds
		Column {
			id: form
			visible: root.editing !== null
			x: 28; y: 22
			width: Math.min(620, parent.width - 56)
			spacing: 16
			Field { id: nameField; width: parent.width; height: 42; hint: "Name of the rule, like “Lecture notes”" }
			component Box: Rectangle {
				default property alias inside: boxColumn.data
				width: form.width
				height: boxColumn.height + 32
				radius: 14
				color: FilesLook.surface
				Column { id: boxColumn; x: 16; y: 16; width: parent.width - 32; spacing: 12 }
			}
			component Label: Text { color: Theme.textDim; font.pixelSize: 12 }
			Box {
				Row {
					spacing: 10
					Text { text: "When"; color: Theme.text; font { pixelSize: 14; weight: Font.Bold } anchors.verticalCenter: parent.verticalCenter }
					TagChip { name: root.every ? "all" : "any"; tone: Theme.slider; size: 28; anchors.verticalCenter: parent.verticalCenter; onClicked: { root.every = !root.every; root.check(); } }
					Text { text: "of these is true"; color: Theme.textDim; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
				}
				Label { text: "Name ends with" }
				Field { id: exts; width: parent.width; height: 40; hint: ".png .jpg .webp"; onTextChanged: root.check() }
				Label { text: "Name has any of these words" }
				Field { id: words; width: parent.width; height: 40; hint: "lecture receipt"; onTextChanged: root.check() }
				Label { text: "And only in this folder (leave empty for everywhere)" }
				Field { id: folder; width: parent.width; height: 40; hint: "~/Downloads"; onTextChanged: root.check() }
			}
			Box {
				Text { text: "Then"; color: Theme.text; font { pixelSize: 14; weight: Font.Bold } }
				Row {
					spacing: 10
					Label { text: "Add"; anchors.verticalCenter: parent.verticalCenter }
					TagChip {
						id: tagPick
						anchors.verticalCenter: parent.verticalCenter
						name: (root.tagNow?.name ?? "Pick a tag") + "  ▾"
						tone: root.tagNow?.color ?? Theme.slider
						size: 30
						onClicked: tagMenu.show(tagPick)
					}
				}
				Row {
					spacing: 12
					Toggle { on: root.kinds; onToggled: on => root.kinds = on; anchors.verticalCenter: parent.verticalCenter }
					Label { width: form.width - 100; wrapMode: Text.Wrap; anchors.verticalCenter: parent.verticalCenter; text: "And the tag inside it for the file's kind (PNG, Python, MP3…), going by the endings each of those tags has" }
				}
			}
			Rectangle {
				width: parent.width
				height: 50
				radius: 14
				color: FilesLook.raised
				Text {
					x: 16
					anchors.verticalCenter: parent.verticalCenter
					textFormat: Text.StyledText
					text: !root.preview ? "Counting…" : "Fits <b>" + root.preview.matches + (root.preview.matches === 1 ? " file" : " files") + "</b> you have now." +
						(root.preview.missing ? " " + root.preview.missing + " of them don't have the tag yet." : "")
					color: Theme.text
					font.pixelSize: 13
				}
			}
			Row {
				spacing: 8
				PillButton {
					text: root.editing?.id ? "Save" + (root.preview?.missing ? " and tag the " + root.preview.missing : "") : "Make the rule"
					strong: true
					enabled: root.tag > 0 && (exts.text.trim() !== "" || words.text.trim() !== "" || folder.text.trim() !== "")
					onClicked: root.app.backend.ask("rule-save", {
						rule: root.editing.id || null, name: nameField.text || ("Tag " + (root.tagNow?.name ?? "")), tag: root.tag, exts: exts.text,
						words: words.text, folder: folder.text, kinds: root.kinds, every: root.every, enabled: root.editing.enabled ?? true
					}, m => { root.editing = Object.assign({}, root.editing, { id: m.rule }); root.load(); root.app.reload(); root.app.say("Rule saved"); })
				}
				PillButton {
					visible: (root.editing?.id ?? 0) > 0
					text: "Delete rule"
					tone: Theme.danger
					onClicked: root.app.backend.ask("rule-delete", { rule: root.editing.id }, () => { root.editing = null; root.load(); root.app.reload(); })
				}
			}
			Text { width: parent.width; wrapMode: Text.Wrap; text: "A tag you take off a file yourself stays off, even if a rule fits it."; color: Theme.textDim; font.pixelSize: 12 }
		}
	}

	FilesPopup {
		id: tagMenu
		parent: root.app.popupLayer
		boxWidth: 260
		FilesScrollBar { flick: tagFlick; x: tagFlick.x + tagFlick.width - 13; y: tagFlick.y; height: tagFlick.height }
		Flickable {
			id: tagFlick
			x: 6; y: 6
			width: 248
			height: Math.min(tagList.height, 340)
			contentHeight: tagList.height
			clip: true
			Column {
				id: tagList
				width: parent.width
				Repeater {
					model: root.app.tagsInOrder
					Rectangle {
						required property var modelData
						width: tagList.width
						height: 32
						radius: 8
						color: Qt.alpha(Theme.text, pick.containsMouse ? 0.1 : 0)
						Rectangle { x: modelData.parent ? 26 : 12; anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: modelData.color }
						Text { x: modelData.parent ? 46 : 32; anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 13 }
						MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.tag = modelData.id; tagMenu.hide(); root.check(); } }
					}
				}
			}
		}
	}
}
