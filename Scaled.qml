import QtQuick

// Fills its parent, with everything inside drawn at the size set in awl's config.
Item {
	width: parent ? parent.width / Theme.scale : 0
	height: parent ? parent.height / Theme.scale : 0
	scale: Theme.scale
	transformOrigin: Item.TopLeft
}
