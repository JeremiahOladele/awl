import QtQuick
import QtQuick.Effects

// Writing for a celebration: fancy letters that hop in one after another, in a rainbow that drifts
// across them, with a glow. Used by the New Year's fireworks (NewYearShow.qml, FireworksPage.qml).
// The font comes with noto-fonts, which awl's package needs anyway.
Item {
	id: root
	property string text: ""
	property real size: 60 // of the letters, px
	property int wait: 0 // ms before the first letter comes
	property bool moving: true // the colors drift
	implicitWidth: row.width
	implicitHeight: row.height
	layer.enabled: true
	layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "#ff6ad5"; shadowBlur: 1; shadowOpacity: 0.7; blurMax: 32; shadowVerticalOffset: 0; autoPaddingEnabled: true }

	Row {
		id: row
		padding: root.size * 0.22 // the slanted letters reach outside their own boxes
		topPadding: 0; bottomPadding: 0
		layer.enabled: true
		layer.effect: ShaderEffect {
			property real time: 0
			readonly property real slant: height / Math.max(1, width)
			fragmentShader: Qt.resolvedUrl("shaders/festive.frag.qsb")
			NumberAnimation on time { from: 0; to: 100; duration: 100000; loops: Animation.Infinite; running: root.moving && root.visible }
		}
		Repeater {
			model: root.text.split("")
			Text {
				id: letter
				required property string modelData
				required property int index
				text: modelData
				color: "white"
				font { family: "Noto Serif Display"; pixelSize: root.size; weight: Font.Black; italic: true }
				opacity: 0
				scale: 0.2
				SequentialAnimation {
					running: true
					PauseAnimation { duration: root.wait + letter.index * 45 }
					ParallelAnimation {
						NumberAnimation { target: letter; property: "opacity"; to: 1; duration: 180 }
						NumberAnimation { target: letter; property: "scale"; to: 1; duration: 620; easing { type: Easing.OutBack; overshoot: 2.6 } }
					}
				}
			}
		}
	}
}
