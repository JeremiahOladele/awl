pragma Singleton
import Quickshell
import QtQuick

// What's really behind awl's glass while a panel is out: the wallpaper, or the apps on top of it.
// BackdropEye.qml (one a screen, in Frame.qml) looks and fills this in; Theme.qml picks dark or light
// writing by it. With no panel out, and in awl's apps, it says nothing and the wallpaper decides.
Singleton {
	property real brightness: -1 // 0 to 1; -1: nothing to say
	// The glass is at least this strong, for spots behind it that the writing wouldn't show on
	property real thicker: 0
	Behavior on thicker { NumberAnimation { duration: Theme.ms(180) } }
	property Item picture: null // a tiny picture of all of that screen (ClothField.qml colors its net by it)
}
