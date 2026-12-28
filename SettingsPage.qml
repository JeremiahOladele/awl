import QtQuick

// One page of the Settings app: its cards, one under the other, scrolling. A card whose title is
// `flash` is scrolled to (the card points itself out with `lit: page.flash === title`).
Flickable {
	id: root
	property string flash
	property bool showing
	default property alias cards: column.data
	property alias overlay: fixed.data // stays at the top while the cards scroll
	contentHeight: column.height + 40
	clip: true
	boundsBehavior: Flickable.StopAtBounds
	Column {
		id: column
		x: Math.max(0, (root.width - width) / 2 - 8)
		y: 8
		width: Math.min(680, root.width - 30)
		spacing: 12
	}
	Item {
		id: fixed
		parent: root
		z: 5
		x: column.x
		y: 8
		width: column.width
	}
	onFlashChanged: if (flash) Qt.callLater(() => {
		const card = Array.from(column.children).find(c => c.title === root.flash);
		if (card) glide.to = Math.max(0, Math.min(contentHeight - height, card.y - 8)), glide.restart();
	})
	NumberAnimation { id: glide; target: root; property: "contentY"; duration: Theme.ms(300); easing.type: Easing.OutCubic }
}
