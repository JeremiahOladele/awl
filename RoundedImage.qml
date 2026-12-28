import QtQuick
import Quickshell.Widgets

// Picture that covers its area, with rounded corners.
ClippingRectangle {
	property alias source: picture.source
	color: "transparent"
	Image {
		id: picture
		anchors.fill: parent
		fillMode: Image.PreserveAspectCrop
		asynchronous: true
	}
}
