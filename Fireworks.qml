import QtQuick

// Fireworks over the whole area: launch(x, y) sends a rocket up from the bottom that bursts there.
// The bursts are drawn and moved on the GPU (shaders/firework.vert). Nothing runs when none are up.
Item {
	id: root
	property real unit: 1 // how big: 1 for an area 720 px high
	property int launched: 0
	property int burstAt: 0
	readonly property var colors: ["#ff3d7f", "#ffb52e", "#4dff9a", "#3db8ff", "#b066ff", "#ff7a3d", "#ff5cf0", "#fff0c4"]

	function launch(x: real, y: real): void {
		rockets.itemAt(launched % rockets.count)?.fire(x, y);
		launched++;
	}
	function surprise(): void { launch(width * (0.1 + 0.8 * Math.random()), height * (0.1 + 0.36 * Math.random())); }

	Repeater {
		id: bursts
		model: 12
		ShaderEffect {
			id: burst
			width: 100; height: 100 // (the sparks go where the shader puts them)
			visible: life.running
			blending: true
			mesh: GridMesh { resolution: Qt.size(burst.squares * 2 - 1, 1) }
			vertexShader: Qt.resolvedUrl("shaders/firework.vert.qsb")
			fragmentShader: Qt.resolvedUrl("shaders/firework.frag.qsb")
			property real time: 0
			readonly property real tail: 6
			readonly property real squares: 100 * tail // a hundred sparks
			property real seed: 0
			property real size: 0
			readonly property real dot_: 9 * root.unit
			property real two: 0
			property vector2d middle: Qt.vector2d(0, 0)
			property color color1: "white"
			property color color2: "white"
			function go(x: real, y: real, color: int): void {
				middle = Qt.vector2d(x, y);
				seed = Math.random() * 10;
				size = (130 + 80 * Math.random()) * root.unit;
				two = Math.random() < 0.65 ? 1 : 0; // most have two colors
				color1 = root.colors[color];
				color2 = root.colors[(color + 1 + Math.floor(Math.random() * (root.colors.length - 1))) % root.colors.length];
				life.restart();
			}
			NumberAnimation { id: life; target: burst; property: "time"; from: 0; to: 2.7; duration: 2700 }
		}
	}
	Repeater {
		id: rockets
		model: 8
		Rectangle {
			id: rocket
			property real toX: 0
			property real toY: 0
			property int tint: 0
			width: 4 * root.unit; height: 34 * root.unit; radius: width / 2
			visible: climb.running
			gradient: Gradient {
				GradientStop { position: 0; color: "white" }
				GradientStop { position: 0.25; color: root.colors[rocket.tint] }
				GradientStop { position: 1; color: Qt.alpha(root.colors[rocket.tint], 0) }
			}
			function burst(): void { bursts.itemAt(root.burstAt++ % bursts.count)?.go(toX, y, tint); }
			function fire(tx: real, ty: real): void {
				if (climb.running) { climb.stop(); burst(); } // all are up: this one goes off early
				toX = tx; toY = ty;
				x = tx - width / 2;
				tint = Math.floor(Math.random() * root.colors.length);
				climb.duration = 380 + 620 * Math.max(0, root.height - ty) / Math.max(1, root.height);
				climb.restart();
			}
			NumberAnimation {
				id: climb
				target: rocket
				property: "y"
				from: root.height
				to: rocket.toY
				easing.type: Easing.OutQuad
				onFinished: rocket.burst()
			}
		}
	}
}
