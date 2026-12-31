import Quickshell
import QtQuick

// The Vault tab of the top-right panel (PocketPanel.qml): make a vault, unlock it, and keep passwords,
// PINs and recovery codes in it (Keeper.qml). New passwords picked in Flare arrive by themselves. Its size is its own: as tall as what it shows, up to
// `room`, where the list scrolls.
Item {
	id: root
	property real room: 600            // the most height it may take
	property bool shown: false
	implicitWidth: 400
	implicitHeight: body.height

	property string view: "list"       // unlocked: "list", "add", "edit", "password"
	property string editing: ""        // the item's id, in "edit"
	property string opened: ""         // the item shown in full in the list
	property string sure: ""           // the item asked about being deleted
	property bool withCode: false      // unlocking with the recovery code
	property string search: ""
	onShownChanged: if (shown) Qt.callLater(focusFirst)
	Connections {
		target: Keeper
		function onUnlockedChanged() {
			root.view = "list"; root.opened = ""; root.sure = ""; root.withCode = false; root.search = "";
			Qt.callLater(root.focusFirst);
		}
		function onExistsChanged() { Qt.callLater(root.focusFirst); }
	}
	function focusFirst(): void {
		if (!root.shown) return;
		if (!Keeper.exists) newPass.take();
		else if (!Keeper.unlocked) (root.withCode ? codeField : passField).take();
		else if (Keeper.mustChange) changeNew.take();
		else if (view === "list") searchField.take();
	}

	component Tiny: Rectangle {
		id: tiny
		property string icon
		property string tip: ""
		property bool lit: false
		signal clicked
		width: 32; height: 32; radius: 16
		color: Qt.alpha(Theme.text, hit.containsMouse || lit ? 0.16 : 0.07)
		Icon { anchors.centerIn: parent; name: tiny.icon; size: 15; color: Theme.text }
		MouseArea { id: hit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tiny.clicked() }
		Tip { text: tiny.tip; visible: hit.containsMouse && tiny.tip !== "" }
	}
	component Words: Text {
		width: parent?.width ?? 0
		wrapMode: Text.Wrap
		color: Theme.textDim
		font.pixelSize: 12
	}
	component Problem: Text {
		width: parent?.width ?? 0
		visible: text !== ""
		wrapMode: Text.Wrap
		color: Theme.danger
		font.pixelSize: 12
	}

	Column {
		id: body
		width: parent.width
		spacing: 12

		// ---- GnuPG missing
		Column {
			visible: !Keeper.hasGpg
			width: parent.width
			spacing: 10
			Words { text: "The vault is locked with GnuPG, which isn't installed." }
			InstallHint { width: parent.width; about: ""; command: "sudo pacman -S --needed gnupg"; onCheckAgain: Keeper.send({ do: "status" }) }
		}

		// ---- a recovery code, shown once
		Column {
			visible: Keeper.hasGpg && Keeper.recovery !== ""
			width: parent.width
			spacing: 10
			Text { text: "Your recovery code"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Words { text: "If you ever forget the vault password, this opens it. Write it down and keep it somewhere safe, away from this computer. It's shown only now." }
			Rectangle {
				width: parent.width
				height: 52
				radius: 14
				color: Qt.alpha(Theme.text, 0.09)
				Text {
					anchors.centerIn: parent
					text: Keeper.recovery
					color: Theme.text
					font { pixelSize: 18; family: "monospace"; weight: Font.DemiBold; letterSpacing: 1 }
				}
			}
			Row {
				spacing: 8
				PillButton { height: 34; icon: "copy"; text: "Copy"; onClicked: Keeper.copyRecovery() }
				PillButton { height: 34; strong: true; icon: "check"; text: "I've written it down"; onClicked: { Keeper.recoveryNoted(); Qt.callLater(root.focusFirst); } }
			}
		}

		// ---- no vault yet
		Column {
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.ready && !Keeper.exists
			width: parent.width
			spacing: 10
			Text { text: "Make your vault"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Words { text: "One password for all the others: the passwords, PINs and recovery codes sites and apps give you. Locked, it can't be read by anyone without this password, not even with admin rights." }
			Field { id: newPass; width: parent.width; hidden: true; icon: "lock"; hint: "Vault password (8 characters or more)"; onAccepted: newPass2.take() }
			Field { id: newPass2; width: parent.width; hidden: true; icon: "lock"; hint: "The same password again"; onAccepted: makeIt.clicked() }
			Problem { text: newPass2.text !== "" && newPass.text !== newPass2.text ? "The two passwords aren't the same." : Keeper.error }
			Words { text: "There's no way to read the vault without this password or the recovery code you'll get next, so pick one you'll remember." }
			PillButton {
				id: makeIt
				height: 36
				strong: true
				icon: Keeper.busy ? "" : "lock"
				text: Keeper.busy ? "Making it…" : "Make the vault"
				opacity: enabled ? 1 : 0.5
				enabled: !Keeper.busy && newPass.text.length >= 8 && newPass.text === newPass2.text
				onClicked: if (enabled) { Keeper.create(newPass.text); newPass.text = ""; newPass2.text = ""; }
			}
		}

		// ---- locked
		Column {
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.exists && !Keeper.unlocked
			width: parent.width
			spacing: 10
			Row {
				spacing: 10
				Icon { name: "lock"; size: 20; anchors.verticalCenter: parent.verticalCenter }
				Text { text: "The vault is locked"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } anchors.verticalCenter: parent.verticalCenter }
			}
			Field { id: passField; visible: !root.withCode; width: parent.width; hidden: true; icon: "key"; hint: "Vault password"; onAccepted: openIt.clicked() }
			Field { id: codeField; visible: root.withCode; width: parent.width; icon: "key"; hint: "Recovery code (XXXXX-XXXXX-XXXXX-XXXXX)"; onAccepted: openIt.clicked() }
			Problem { text: Keeper.error }
			Row {
				spacing: 8
				PillButton {
					id: openIt
					height: 36
					strong: true
					icon: Keeper.busy ? "" : "unlock"
					text: Keeper.busy ? "Checking…" : "Unlock"
					onClicked: {
						if (Keeper.busy) return;
						if (root.withCode) { Keeper.unlockRecovery(codeField.text); codeField.text = ""; }
						else { Keeper.unlock(passField.text); passField.text = ""; }
					}
				}
				PillButton {
					height: 36
					text: root.withCode ? "Use the password" : "Forgot it?"
					onClicked: { root.withCode = !root.withCode; Keeper.error = ""; Qt.callLater(root.focusFirst); }
				}
			}
			Words { visible: root.withCode; text: "After the recovery code, you choose a new vault password, and get a new recovery code." }
		}

		// ---- opened with the recovery code: a new password first
		Column {
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.unlocked && Keeper.mustChange
			width: parent.width
			spacing: 10
			Text { text: "Choose a new vault password"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Field { id: changeNew; width: parent.width; hidden: true; icon: "lock"; hint: "New vault password"; onAccepted: changeNew2.take() }
			Field { id: changeNew2; width: parent.width; hidden: true; icon: "lock"; hint: "The same password again"; onAccepted: setNew.clicked() }
			Problem { text: changeNew2.text !== "" && changeNew.text !== changeNew2.text ? "The two passwords aren't the same." : Keeper.error }
			PillButton {
				id: setNew
				height: 36
				strong: true
				text: Keeper.busy ? "Saving…" : "Save it"
				opacity: enabled ? 1 : 0.5
				enabled: !Keeper.busy && changeNew.text.length >= 8 && changeNew.text === changeNew2.text
				onClicked: if (enabled) { Keeper.changePassword("", changeNew.text); changeNew.text = ""; changeNew2.text = ""; }
			}
		}

		// ---- open: the list
		Column {
			id: listing
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.unlocked && !Keeper.mustChange && root.view === "list"
			width: parent.width
			spacing: 10
			Row {
				width: parent.width
				spacing: 8
				Field {
					id: searchField
					visible: Keeper.items.length > 0
					width: parent.width - addButton.width - lockButton.width - 16
					icon: "search"
					hint: "Search your " + Keeper.items.length + (Keeper.items.length === 1 ? " saved item" : " saved items")
					onTextChanged: root.search = text
				}
				PillButton {
					visible: Keeper.items.length === 0
					anchors.verticalCenter: parent.verticalCenter
					height: 42
					width: parent.width - lockButton.width - 8
					strong: true
					icon: "plus"
					text: "Add a password or codes"
					onClicked: { root.view = "add"; form.load(null); }
				}
				Tiny { id: addButton; visible: Keeper.items.length > 0; anchors.verticalCenter: parent.verticalCenter; width: 42; height: 42; radius: 21; icon: "plus"; tip: "Add a password or codes"; onClicked: { root.view = "add"; form.load(null); } }
				Tiny { id: lockButton; anchors.verticalCenter: parent.verticalCenter; width: 42; height: 42; radius: 21; icon: "lock"; tip: "Lock now"; onClicked: Keeper.lock() }
			}
			Words {
				visible: Keeper.items.length === 0
				text: "Keep a password, a PIN, or the recovery codes a site gave you. Copying one takes it off the clipboard again after 30 seconds, and leaves it out of the clipboard history."
			}
			Flickable {
				id: scroller
				readonly property var shownItems: Keeper.items.filter(i => root.search === "" || (i.name + " " + i.user + " " + i.note).toLowerCase().includes(root.search.toLowerCase()))
				width: parent.width
				height: Math.min(contentHeight, Math.max(160, root.room - 160))
				contentHeight: rows.height
				clip: true
				boundsBehavior: Flickable.StopAtBounds
				Column {
					id: rows
					width: parent.width
					spacing: 6
					Repeater {
						model: scroller.shownItems
						Rectangle {
							id: row
							required property var modelData
							readonly property bool isOpen: root.opened === modelData.id
							readonly property string secret: Keeper.revealed[modelData.id] ?? ""
							readonly property bool showing: secret !== "" || Keeper.revealed[modelData.id] === ""
							readonly property var lines: secret.split("\n").map(s => s.trim()).filter(s => s)
							width: rows.width
							height: inner.height + 20
							radius: 16
							color: Qt.alpha(Theme.text, isOpen ? 0.1 : rowHit.containsMouse ? 0.08 : 0.055)
							MouseArea {
								id: rowHit
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: {  // opening one shows its password at once; closing it (or opening another) hides it
									if (root.opened !== "") Keeper.hide(root.opened);
									if (row.isOpen) root.opened = "";
									else { root.opened = row.modelData.id; Keeper.reveal(row.modelData.id); }
									root.sure = "";
								}
							}
							Column {
								id: inner
								x: 14; y: 10
								width: parent.width - 28
								spacing: 8
								Item {
									width: parent.width
									height: 34
									Column {
										anchors { left: parent.left; right: buttons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
										spacing: 1
										Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
										Text {
											width: parent.width
											elide: Text.ElideRight
											visible: text !== ""
											text: [row.modelData.user, row.modelData.lines > 1 ? row.modelData.lines + " codes" : ""].filter(s => s).join(" · ")
											color: Theme.textDim
											font.pixelSize: 11
										}
									}
									Row {
										id: buttons
										anchors { right: parent.right; verticalCenter: parent.verticalCenter }
										spacing: 6
										Tiny { visible: row.modelData.user !== ""; icon: "file"; tip: "Copy the username"; onClicked: Keeper.copy(row.modelData.id, "user", 0) }
										Tiny { visible: row.modelData.hasSecret && row.modelData.lines <= 1; icon: "copy"; tip: "Copy the password"; onClicked: Keeper.copy(row.modelData.id, "secret", 0) }
										Tiny {
											visible: row.modelData.hasSecret
											icon: row.showing ? "eye-off" : "eye"
											lit: row.showing
											tip: row.showing ? "Hide" : "Show"
											onClicked: { if (row.showing) Keeper.hide(row.modelData.id); else { Keeper.reveal(row.modelData.id); root.opened = row.modelData.id; } }
										}
									}
								}
								// shown: the password, or each code with its own copy button
								Column {
									visible: row.showing
									width: parent.width
									spacing: 4
									Repeater {
										model: row.showing ? row.lines : []
										Rectangle {
											required property string modelData
											required property int index
											width: inner.width
											height: 34
											radius: 10
											color: Qt.alpha(Theme.text, 0.07)
											TextEdit {
												anchors { left: parent.left; leftMargin: 12; right: lineCopy.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
												text: parent.modelData
												readOnly: true
												selectByMouse: true
												color: Theme.text
												selectionColor: Qt.alpha(Theme.slider, 0.6)
												font { pixelSize: 14; family: "monospace" }
												clip: true
											}
											Tiny { id: lineCopy; width: 26; height: 26; radius: 13; anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter } icon: "copy"; tip: "Copy"; onClicked: Keeper.copy(row.modelData.id, "line", parent.index) }
										}
									}
								}
								Words { visible: row.isOpen && row.modelData.note !== ""; text: row.modelData.note; color: Theme.text }
								Flow {
									width: parent.width
									visible: row.isOpen
									spacing: 8
									PillButton { height: 30; icon: "edit"; text: "Edit"; onClicked: { Keeper.reveal(row.modelData.id); root.editing = row.modelData.id; form.load(row.modelData); root.view = "edit"; } }
									PillButton { visible: row.modelData.before > 0; height: 30; icon: "copy"; text: "Copy the old one"; onClicked: Keeper.copy(row.modelData.id, "before", 0) }
									PillButton {
										height: 30
										icon: "trash"
										tone: root.sure === row.modelData.id ? Theme.danger : Theme.text
										text: root.sure === row.modelData.id ? "Delete it for good?" : "Delete"
										onClicked: { if (root.sure === row.modelData.id) { Keeper.removeItem(row.modelData.id); root.sure = ""; root.opened = ""; } else root.sure = row.modelData.id; }
									}
								}
							}
						}
					}
				}
			}
			Words { visible: Keeper.items.length > 0 && scroller.shownItems.length === 0; text: "Nothing kept matches “" + root.search + "”." }
			Row {
				width: parent.width
				Text {
					width: parent.width - changeLink.width
					anchors.verticalCenter: parent.verticalCenter
					text: Keeper.note || "Locks itself after 5 minutes without use."
					color: Keeper.note ? Theme.good : Theme.textDim
					font.pixelSize: 11
					elide: Text.ElideRight
				}
				Text {
					id: changeLink
					text: "Change vault password"
					color: Theme.textDim
					font { pixelSize: 11; underline: changeHit.containsMouse }
					MouseArea { id: changeHit; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { Keeper.error = ""; root.view = "password"; Qt.callLater(() => oldPass.take()); } }
				}
			}
		}

		// ---- open: adding or editing one
		Column {
			id: form
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.unlocked && !Keeper.mustChange && (root.view === "add" || root.view === "edit")
			width: parent.width
			spacing: 10
			property bool filled: false
			// the secret arrives a moment after Edit is pressed (it's asked for then)
			// (an item kept with no password comes back as "": arrived all the same)
			readonly property var waitingSecret: root.view === "edit" ? Keeper.revealed[root.editing] : undefined
			onWaitingSecretChanged: if (root.view === "edit" && !filled && waitingSecret !== undefined) { secretBox.text = waitingSecret; filled = true; }
			function load(item: var): void {
				nameField.text = item?.name ?? "";
				userField.text = item?.user ?? "";
				noteField.text = item?.note ?? "";
				secretBox.text = item ? (Keeper.revealed[item.id] ?? "") : "";
				filled = !item || Keeper.revealed[item.id] !== undefined;
				Keeper.error = "";
				Qt.callLater(() => nameField.take());
			}
			function done(): void { Keeper.hide(root.editing); root.editing = ""; root.view = "list"; Qt.callLater(root.focusFirst); }
			Text { text: root.view === "add" ? "Keep something new" : "Edit"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Text { text: "What it's for"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold; topPadding: 2 }
			Field { id: nameField; width: parent.width; icon: "globe"; hint: "Like Steam, or GitHub recovery codes"; onAccepted: userField.take() }
			Text { text: "Username or email (if there is one)"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold; topPadding: 2 }
			Field { id: userField; width: parent.width; icon: "info"; hint: "you@example.com"; onAccepted: secretBox.forceActiveFocus() }
			Item {
				width: parent.width
				height: 26
				Text { anchors.verticalCenter: parent.verticalCenter; text: "Password, PIN or codes"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
				PillButton { // a strong one made up, for an app or a site that wants a new password
					anchors { right: parent.right; verticalCenter: parent.verticalCenter }
					height: 26
					icon: "key"
					text: "Suggest one"
					onClicked: Keeper.suggest()
				}
				Connections {
					target: Keeper
					function onSuggestedChanged() {
						if (Keeper.suggested === "") return;
						if (form.visible) { form.filled = true; secretBox.text = Keeper.suggested; }
						Keeper.suggested = "";
					}
				}
			}
			Rectangle {
				width: parent.width
				height: Math.max(84, Math.min(180, secretBox.contentHeight + 24))
				radius: 16
				color: Qt.alpha(Theme.text, 0.09)
				border { width: 1; color: Qt.alpha(Theme.text, secretBox.activeFocus ? 0.3 : 0.14) }
				Flickable {
					id: secretFlick
					anchors { fill: parent; margins: 12 }
					contentHeight: secretBox.contentHeight
					clip: true
					boundsBehavior: Flickable.StopAtBounds
					TextEdit {
						id: secretBox
						onTextChanged: if (activeFocus) form.filled = true  // typed in: theirs, whatever was kept before
						width: secretFlick.width
						color: Theme.text
						selectionColor: Qt.alpha(Theme.slider, 0.6)
						font { pixelSize: 14; family: "monospace" }
						wrapMode: TextEdit.WrapAnywhere
						selectByMouse: true
						Text {
							visible: secretBox.text === ""
							width: parent.width
							wrapMode: Text.Wrap
							text: "Type or paste it here. For recovery codes, one a line: each gets its own copy button."
							color: Theme.textDim
							font { pixelSize: 13 }
						}
					}
				}
			}
			Text { text: "Note (if you like)"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold; topPadding: 2 }
			Field { id: noteField; width: parent.width; icon: "edit"; hint: "Anything to remember about it"; onAccepted: saveIt.clicked() }
			Problem { text: nameField.text.trim() !== "" && secretBox.text.trim() === "" && form.filled ? "Put the password, PIN or codes in the box above to save it." : "" ; color: Theme.textDim }
			Problem { text: Keeper.error }
			Row {
				spacing: 8
				PillButton {
					id: saveIt
					height: 34
					strong: true
					icon: "check"
					text: "Save"
					opacity: enabled ? 1 : 0.5
					enabled: nameField.text.trim() !== "" && secretBox.text.trim() !== "" && form.filled
					onClicked: {
						if (!enabled) return;
						const item = { name: nameField.text.trim(), user: userField.text.trim(), secret: secretBox.text.replace(/\s+$/, ""), note: noteField.text.trim() };
						if (root.view === "add") Keeper.addItem(item); else Keeper.editItem(root.editing, item);
						secretBox.text = "";
						form.done();
					}
				}
				PillButton { height: 34; text: "Cancel"; onClicked: { secretBox.text = ""; form.done(); } }
			}
		}

		// ---- open: changing the vault password
		Column {
			visible: Keeper.hasGpg && Keeper.recovery === "" && Keeper.unlocked && !Keeper.mustChange && root.view === "password"
			width: parent.width
			spacing: 10
			Text { text: "Change the vault password"; color: Theme.text; font { pixelSize: 15; weight: Font.DemiBold } }
			Field { id: oldPass; width: parent.width; hidden: true; icon: "key"; hint: "The vault password now"; onAccepted: newOne.take() }
			Field { id: newOne; width: parent.width; hidden: true; icon: "lock"; hint: "New vault password (8 characters or more)"; onAccepted: newOne2.take() }
			Field { id: newOne2; width: parent.width; hidden: true; icon: "lock"; hint: "The same password again"; onAccepted: changeIt.clicked() }
			Problem { text: newOne2.text !== "" && newOne.text !== newOne2.text ? "The two new passwords aren't the same." : Keeper.error }
			Words { text: "Your recovery code stays the same." }
			Row {
				spacing: 8
				PillButton {
					id: changeIt
					height: 34
					strong: true
					text: Keeper.busy ? "Saving…" : "Change it"
					opacity: enabled ? 1 : 0.5
					enabled: !Keeper.busy && oldPass.text !== "" && newOne.text.length >= 8 && newOne.text === newOne2.text
					onClicked: if (enabled) { Keeper.changePassword(oldPass.text, newOne.text); oldPass.text = ""; newOne.text = ""; newOne2.text = ""; }
				}
				PillButton { height: 34; text: "Back"; onClicked: { oldPass.text = ""; newOne.text = ""; newOne2.text = ""; Keeper.error = ""; root.view = "list"; } }
			}
		}
		Connections {
			target: Keeper
			function onNoteChanged() { if (Keeper.note === "Vault password changed.") root.view = "list"; }
		}

		Text {
			visible: Keeper.hasGpg && !Keeper.ready
			text: "Opening the vault…"
			color: Theme.textDim
			font.pixelSize: 12
		}
	}
}
