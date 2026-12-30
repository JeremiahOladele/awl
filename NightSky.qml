import QtQuick

// What the fireworks go off against: a night sky, violet over the city's glow
Rectangle {
	gradient: Gradient {
		GradientStop { position: 0; color: "#0a0724" }
		GradientStop { position: 0.45; color: "#2a0f55" }
		GradientStop { position: 0.8; color: "#6b1a66" }
		GradientStop { position: 1; color: "#b8425f" }
	}
}
