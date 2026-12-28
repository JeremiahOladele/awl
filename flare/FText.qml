import QtQuick

// Text in Flare's look. `kind`: "title", "body" (default) or "small".
Text {
	property string kind: "body"
	color: kind === "small" ? Fl.muted : Fl.text
	font.pixelSize: kind === "title" ? 17 : kind === "small" ? 12 : 13
	font.weight: kind === "title" ? Font.Bold : Font.Normal
	wrapMode: Text.WordWrap
	lineHeight: 1.15
}
