import QtQuick

// Asks for one line: a name for something new or renamed, or an archive's password. It stays open and
// says what's wrong when the answer doesn't do.
// ask({ title, text, button, stem, password, note, then: (answer, done) => … }): done("") closes it,
// done("what's wrong") doesn't. stem: only the name is selected, not its ending.
FilesPopup {
	id: root
	boxWidth: 340
	property var want: ({})
	property string problem: ""
	property bool busy: false
	property int turn: 0
	function ask(what: var, from: Item): void {
		want = what;
		problem = "";
		busy = false;
		turn++;
		input.text = what.text ?? "";
		show(from);
		input.forceActiveFocus();
		const dot = input.text.lastIndexOf(".");
		if (what.stem && dot > 0) input.select(0, dot); else input.selectAll();
	}
	function done(): void {
		if (busy || !input.text.trim()) return;
		busy = true;
		const mine = turn;
		want.then(input.text, wrong => {
			if (mine !== root.turn) return; // closed and asked something else meanwhile
			root.busy = false;
			if (wrong) { root.problem = wrong; input.selectAll(); input.forceActiveFocus(); }
			else root.hide();
		});
	}
	onClosed: { turn++; input.text = ""; }
	Column {
		x: 18
		y: 16
		width: root.boxWidth - 36
		spacing: 12
		bottomPadding: 14
		Text { width: parent.width; wrapMode: Text.Wrap; text: root.want.title ?? ""; color: Theme.text; font { pixelSize: 14; weight: Font.DemiBold } }
		Text { visible: text !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.want.note ?? ""; color: Theme.textDim; font.pixelSize: 12 }
		Rectangle {
			width: parent.width
			height: 38
			radius: 10
			color: Qt.alpha(Theme.text, 0.08)
			border { width: 1; color: root.problem ? Theme.danger : Qt.alpha(Theme.text, input.activeFocus ? 0.3 : 0.14) }
			TextInput {
				id: input
				anchors { left: parent.left; right: parent.right; margins: 12; verticalCenter: parent.verticalCenter }
				color: Theme.text
				selectionColor: Qt.alpha(Theme.slider, 0.6)
				font.pixelSize: 14
				clip: true
				selectByMouse: true
				echoMode: root.want.password ? TextInput.Password : TextInput.Normal
				onTextEdited: root.problem = ""
				Keys.onReturnPressed: root.done()
				Keys.onEnterPressed: root.done()
			}
		}
		Text { visible: root.problem !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.problem; color: Theme.danger; font.pixelSize: 12 }
		Row {
			anchors.right: parent.right
			spacing: 8
			PillButton { height: 32; text: "Cancel"; onClicked: root.hide() }
			PillButton { height: 32; text: root.want.button ?? "OK"; strong: true; enabled: !root.busy; onClicked: root.done() }
		}
	}
}
