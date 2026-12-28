import QtQuick
import calamares.slideshow 1.0

Presentation {
    id: presentation
    Timer { interval: 6000; running: presentation.activatedInCalamares; repeat: true; onTriggered: presentation.goToNextSlide() }
    Slide {
        Text { anchors.centerIn: parent; width: parent.width * 0.8; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; font.pixelSize: 22
            text: "Putting awl on your computer. This takes a few minutes, and needs no internet." }
    }
    Slide {
        Text { anchors.centerIn: parent; width: parent.width * 0.8; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; font.pixelSize: 22
            text: "When you first log in, a short tour shows you around. Take it again any time from Settings › About this PC." }
    }
    function onActivate() { }
    function onLeave() { }
}
