import Quickshell
import Quickshell.Wayland
import QtQuick

// The lock screen (Lock.qml has what it does). While locked, the compositor shows only this, on every
// screen, and only it gets the keyboard and mouse. Should awl stop while locked, the screen stays
// locked (Hyprland shows a notice); awl started again takes the lock back
// (misc:allow_session_lock_restore in hyprland.lua).
Scope {
	WlSessionLock {
		id: lock
		locked: Lock.locked
		onSecureStateChanged: Lock.secure = secure
		LockSurface {}
	}
}
