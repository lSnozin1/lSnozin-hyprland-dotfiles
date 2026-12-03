import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

Item {
    id: audioView

    readonly property color bgSurface: "#281a38"
    readonly property color bgSurfaceHover: "#36234b"
    readonly property color accentPink: "#ff79c6"
    readonly property color accentCyan: "#8be9fd"
    readonly property color textPrimary: "#f8f8f2"
    readonly property color textMuted: "#b4a7c7"

    readonly property var streamNodes: {
        const vals = Pipewire.nodes.values
        if (!vals) return []
        const list = []
        for (let i = 0; i < vals.length; i++) {
            const n = vals[i]
            if (n && n.audio !== null && n.isStream) {
                list.push(n)
            }
        }
        return list
    }

    PwObjectTracker {
        objects: {
            const list = []
            if (Pipewire.defaultAudioSink) list.push(Pipewire.defaultAudioSink)
            if (Pipewire.defaultAudioSource) list.push(Pipewire.defaultAudioSource)
            for (let i = 0; i < audioView.streamNodes.length; i++) {
                list.push(audioView.streamNodes[i])
            }
            return list
        }
    }

    function nodeTitle(node, fallback) {
        if (!node) return fallback
        const props = node.properties || ({})
        if (node.isStream) {
            return props["application.name"]
                || props["node.description"]
                || node.nickname
                || node.description
                || node.name
                || fallback
        }
        return node.nickname || node.description || node.name || fallback
    }

    function nodeSubtitle(node) {
        if (!node || !node.isStream || !node.properties) return ""
        const media = node.properties["media.name"] || ""
        const title = nodeTitle(node, "")
        return (media && media !== title) ? media : ""
    }

    component AudioChannelRow: Rectangle {
        id: rowRoot
        property var node: null
        property string fallbackTitle: "Audio Device"
        property string badgeText: ""
        property color barColor: audioView.accentPink

        readonly property real maxVol: 1.5
        readonly property bool available: node !== null && node.audio !== null
        readonly property bool muted: available ? node.audio.muted : false
        readonly property real vol: available ? Math.max(0.0, node.audio.volume) : 0.0
        readonly property real fillRatio: Math.min(1.0, Math.max(0.0, vol / maxVol))
        readonly property string titleText: audioView.nodeTitle(node, fallbackTitle)
        readonly property string subText: audioView.nodeSubtitle(node)

        Layout.fillWidth: true
        implicitHeight: subText !== "" ? 64 : 52
        radius: 8
        color: audioView.bgSurface
        border.width: 1
        border.color: muted ? Qt.alpha(audioView.textMuted, 0.2) : Qt.alpha(barColor, 0.35)

        function setVolume(v) {
            if (!available) return
            node.audio.volume = Math.max(0.0, Math.min(maxVol, v))
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.topMargin: 7
            anchors.bottomMargin: 7
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    visible: rowRoot.badgeText !== ""
                    Layout.preferredWidth: badgeLbl.implicitWidth + 10
                    Layout.preferredHeight: 16
                    radius: 4
                    color: Qt.alpha(rowRoot.barColor, 0.18)
                    border.width: 1
                    border.color: Qt.alpha(rowRoot.barColor, 0.45)

                    Text {
                        id: badgeLbl
                        anchors.centerIn: parent
                        text: rowRoot.badgeText
                        color: rowRoot.barColor
                        font.family: "monospace"
                        font.pixelSize: 9
                        font.bold: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: rowRoot.titleText
                        color: rowRoot.muted ? audioView.textMuted : audioView.textPrimary
                        font.family: "monospace"
                        font.pixelSize: 11
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: rowRoot.subText !== ""
                        Layout.fillWidth: true
                        text: rowRoot.subText
                        color: audioView.textMuted
                        font.family: "monospace"
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                Text {
                    Layout.preferredWidth: 40
                    horizontalAlignment: Text.AlignRight
                    text: rowRoot.available
                        ? (rowRoot.muted ? "MUTE" : Math.round(rowRoot.vol * 100) + "%")
                        : "--"
                    color: rowRoot.muted
                        ? audioView.textMuted
                        : (rowRoot.vol > 1.01 ? audioView.accentPink : audioView.accentCyan)
                    font.family: "monospace"
                    font.pixelSize: 11
                    font.bold: true
                }

                Rectangle {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 20
                    radius: 5
                    color: muteMouse.containsMouse ? audioView.bgSurfaceHover : "#1a1025"
                    border.width: 1
                    border.color: rowRoot.muted ? audioView.accentPink : Qt.alpha(audioView.textMuted, 0.35)

                    Text {
                        anchors.centerIn: parent
                        text: rowRoot.muted ? "×" : "♪"
                        color: rowRoot.muted ? audioView.accentPink : audioView.textPrimary
                        font.family: "monospace"
                        font.pixelSize: 12
                        font.bold: true
                    }

                    MouseArea {
                        id: muteMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: rowRoot.available
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (rowRoot.available) {
                                rowRoot.node.audio.muted = !rowRoot.node.audio.muted
                            }
                        }
                    }
                }
            }

            // Interactive Volume Slider
            Item {
                id: sliderBox
                Layout.fillWidth: true
                Layout.preferredHeight: 16

                Rectangle {
                    id: track
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 6
                    radius: 3
                    color: "#130b1c"

                    // 100% unity mark
                    Rectangle {
                        x: Math.round(track.width * (1.0 / rowRoot.maxVol)) - 1
                        y: -2
                        width: 2
                        height: track.height + 4
                        radius: 1
                        color: Qt.alpha(audioView.textMuted, 0.4)
                    }

                    Rectangle {
                        width: Math.max(0, Math.min(track.width, track.width * rowRoot.fillRatio))
                        height: track.height
                        radius: 3
                        color: rowRoot.muted ? Qt.alpha(audioView.textMuted, 0.45) : rowRoot.barColor
                    }
                }

                Rectangle {
                    id: thumb
                    width: 12
                    height: 12
                    radius: 6
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(sliderBox.width - width, sliderBox.width * rowRoot.fillRatio - width / 2))
                    color: rowRoot.muted ? audioView.textMuted : audioView.textPrimary
                    border.width: 2
                    border.color: rowRoot.muted ? "#130b1c" : rowRoot.barColor
                }

                MouseArea {
                    anchors.fill: parent
                    preventStealing: true
                    enabled: rowRoot.available
                    cursorShape: Qt.PointingHandCursor

                    function updateFromX(mx) {
                        const ratio = Math.max(0.0, Math.min(1.0, mx / width))
                        rowRoot.setVolume(ratio * rowRoot.maxVol)
                    }

                    onPressed: mouse => updateFromX(mouse.x)
                    onPositionChanged: mouse => {
                        if (pressed) updateFromX(mouse.x)
                    }
                    onDoubleClicked: rowRoot.setVolume(1.0)
                    onWheel: wheel => {
                        const step = wheel.angleDelta.y > 0 ? 0.05 : -0.05
                        rowRoot.setVolume(rowRoot.vol + step)
                        wheel.accepted = true
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Header (leave right margin for persistent modeButton)
        RowLayout {
            Layout.fillWidth: true
            Layout.rightMargin: 36
            Layout.preferredHeight: 24

            Text {
                text: "AUDIO MIXER"
                color: audioView.accentPink
                font.family: "monospace"
                font.pixelSize: 12
                font.bold: true
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                text: Pipewire.ready
                    ? (audioView.streamNodes.length + " active stream" + (audioView.streamNodes.length === 1 ? "" : "s"))
                    : "Connecting PipeWire..."
                color: audioView.textMuted
                font.family: "monospace"
                font.pixelSize: 10
            }
        }

        Flickable {
            id: mixerFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: mixerCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: mixerCol
                width: mixerFlick.width
                spacing: 7

                Text {
                    text: "DEVICES"
                    color: audioView.accentCyan
                    font.family: "monospace"
                    font.pixelSize: 10
                    font.bold: true
                }

                AudioChannelRow {
                    node: Pipewire.defaultAudioSink
                    fallbackTitle: "No Default Output"
                    badgeText: "OUT"
                    barColor: audioView.accentPink
                }

                AudioChannelRow {
                    node: Pipewire.defaultAudioSource
                    fallbackTitle: "No Default Input"
                    badgeText: "MIC"
                    barColor: audioView.accentCyan
                }

                Text {
                    Layout.topMargin: 4
                    text: "STREAMS"
                    color: audioView.accentCyan
                    font.family: "monospace"
                    font.pixelSize: 10
                    font.bold: true
                }

                Repeater {
                    model: audioView.streamNodes

                    AudioChannelRow {
                        required property var modelData
                        node: modelData
                        fallbackTitle: "Audio Stream"
                        badgeText: "APP"
                        barColor: audioView.accentPink
                    }
                }

                Rectangle {
                    visible: audioView.streamNodes.length === 0
                    Layout.fillWidth: true
                    implicitHeight: 42
                    radius: 8
                    color: "#130b1c"
                    border.width: 1
                    border.color: Qt.alpha(audioView.textMuted, 0.16)

                    Text {
                        anchors.centerIn: parent
                        text: Pipewire.ready ? "No active playback streams" : "Waiting for PipeWire..."
                        color: audioView.textMuted
                        font.family: "monospace"
                        font.pixelSize: 11
                    }
                }
            }
        }
    }
}
