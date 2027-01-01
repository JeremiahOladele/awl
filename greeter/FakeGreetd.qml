import QtQuick
import Quickshell.Services.Greetd

// For testing the login screen only (AWL_GREETER_DRY=1 with AWL_GREETER_FAKE=1); install.sh doesn't
// copy it. Acts like greetd with pam-greetd: a round that waits for a finger (during which nothing
// gets through, as with greetd: a cancel waits for the round to end), then the password asked for.
// "right" is the right password; the person named "nofinger" has no finger added, and "lockedout" has
// had too many wrong passwords.
QtObject {
	id: f
	property bool available: true
	property int state: GreetdState.Inactive
	property string user: ""
	property int round: 1500 // how long the reader waits, ms (5 s in pam-greetd)
	property bool listening: false // in the reader's wait
	property bool cancelLater: false
	property int sessions: 0 // sessions started, for the test to count
	signal authMessage(string message, bool error, bool responseRequired, bool echoResponse)
	signal authFailure(string message)
	signal readyToLaunch
	signal launched
	signal error(string error)

	function note(what: string): void {
		console.log("FAKE", what, JSON.stringify({ user: user, state: state, listening: listening }));
	}
	function createSession(name: string): void {
		if (state !== GreetdState.Inactive) {
			note("createSession refused: " + name);
			error("a session is already going");
			return;
		}
		user = name;
		state = GreetdState.Authenticating;
		sessions++;
		note("createSession " + name);
		if (name === "nofinger") {
			ask();
			return;
		}
		listening = true;
		Qt.callLater(() => f.authMessage("Place your finger on the fingerprint reader", false, false, false));
		waiting.restart();
	}
	property Timer waiting: Timer {
		interval: f.round
		onTriggered: {
			f.listening = false;
			f.note("round over");
			f.ask();
		}
	}
	function ask(): void {
		authMessage("Password: ", false, true, false);
		if (cancelLater) { // a cancel asked for during the round goes through now
			cancelLater = false;
			state = GreetdState.Inactive;
			note("cancelled after the round");
		}
	}
	function touch(right: bool): void {
		if (!listening) {
			note("touch while not listening");
			return;
		}
		if (!right) {
			authMessage("Failed to match fingerprint", true, false, false);
			return;
		}
		waiting.stop();
		listening = false;
		state = GreetdState.ReadyToLaunch;
		note("finger matched");
		readyToLaunch();
	}
	function cancelSession(): void {
		if (listening) {
			cancelLater = true;
			note("cancel waits for the round");
			return;
		}
		state = GreetdState.Inactive;
		note("cancelled");
	}
	function respond(answer: string): void {
		if (listening || state !== GreetdState.Authenticating) {
			note("respond at the wrong time");
			error("not asked");
			return;
		}
		note("respond " + (answer === "right" ? "right" : "wrong"));
		if (user === "lockedout") {
			state = GreetdState.Inactive;
			authMessage("The account is locked due to 3 failed logins.", false, false, false);
			authMessage("(7 minutes left to unlock)", false, false, false);
			authFailure("pam_authenticate: AUTH_ERR");
			return;
		}
		if (answer === "right") {
			state = GreetdState.ReadyToLaunch;
			readyToLaunch();
		} else {
			state = GreetdState.Inactive;
			authFailure("pam_authenticate: AUTH_ERR");
		}
	}
	function launch(command: var, environment: var, quit: bool): void {
		state = GreetdState.Launched;
		note("launch " + user);
	}
}
