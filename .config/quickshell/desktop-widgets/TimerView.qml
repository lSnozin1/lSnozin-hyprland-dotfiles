import QtQuick
import QtQuick.Layouts

Item {
    id: timerView

    property var workspace: null
    readonly property bool customInputActive: customInput.activeFocus

    readonly property color bgSurface: "#281a38"
    readonly property color bgSurfaceHover: "#36234b"
    readonly property color accentPink: "#ff79c6"
    readonly property color accentCyan: "#8be9fd"
    readonly property color textPrimary: "#f8f8f2"
    readonly property color textMuted: "#b4a7c7"

    readonly property int activeTab: workspace ? workspace.timerSubTab : 0
    readonly property bool tRunning: workspace ? workspace.timerRunning : false
    readonly property int tRemaining: workspace ? workspace.timerRemainingSec : 300
    readonly property int tTotal: workspace ? workspace.timerTotalSec : 300
    readonly property bool swRunning: workspace ? workspace.stopwatchRunning : false
    readonly property int swElapsed: workspace ? workspace.stopwatchElapsedMs : 0
    readonly property var swLaps: workspace ? workspace.stopwatchLaps : []

    function formatTimerText(sec) {
        if (workspace) return workspace.formatTimer(sec)
        const s = Math.max(0, sec)
        const mins = Math.floor(s / 60)
        const rem = s % 60
        return String(mins).padStart(2, "0") + ":" + String(rem).padStart(2, "0")
    }

    function formatStopwatchText(ms) {
        if (workspace) return workspace.formatStopwatch(ms)
        return "00:00.0"
    }

    function applyCustomInput() {
        const raw = customInput.text.trim().toLowerCase()
        customInput.focus = false
        if (!workspace || raw === "") return

        let totalSec = 0
        if (raw.indexOf(":") !== -1) {
            const parts = raw.split(":")
            if (parts.length === 2) {
                const m = parseInt(parts[0], 10)
                const s = parseInt(parts[1], 10)
                if (!isNaN(m) && !isNaN(s) && m >= 0 && s >= 0) {
                    totalSec = m * 60 + s
                }
            } else if (parts.length === 3) {
                const h = parseInt(parts[0], 10)
                const m = parseInt(parts[1], 10)
                const s = parseInt(parts[2], 10)
                if (!isNaN(h) && !isNaN(m) && !isNaN(s) && h >= 0 && m >= 0 && s >= 0) {
                    totalSec = h * 3600 + m * 60 + s
                }
            }
        } else if (raw.endsWith("s")) {
            const s = parseInt(raw.slice(0, -1), 10)
            if (!isNaN(s) && s > 0) totalSec = s
        } else if (raw.endsWith("m")) {
            const m = parseInt(raw.slice(0, -1), 10)
            if (!isNaN(m) && m > 0) totalSec = m * 60
        } else {
            const m = parseInt(raw, 10)
            if (!isNaN(m) && m > 0) totalSec = m * 60
        }

        if (totalSec > 0) {
            workspace.setTimerDuration(Math.min(totalSec, 359999))
            customInput.text = ""
        }
    }

    component PillButton: Rectangle {
        id: pill
        property string label: ""
        property bool active: false
        property bool primary: false
        property color customAccent: timerView.accentPink
        signal clicked()

        radius: 6
        color: {
            if (primary) {
                return pillMouse.containsMouse
                    ? Qt.lighter(customAccent, 1.1)
                    : customAccent
            }
            if (active) return Qt.alpha(customAccent, 0.22)
            return pillMouse.containsMouse ? timerView.bgSurfaceHover : timerView.bgSurface
        }
        border.width: 1
        border.color: (primary || active) ? customAccent : Qt.alpha(timerView.textMuted, 0.22)

        Text {
            anchors.centerIn: parent
            text: pill.label
            color: pill.primary
                ? "#1a1025"
                : (pill.active ? pill.customAccent : timerView.textPrimary)
            font.family: "monospace"
            font.pixelSize: 11
            font.bold: true
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.clicked()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        // Top Sub-tab Switcher (keep right margin clear of modeButton)
        RowLayout {
            Layout.fillWidth: true
            Layout.rightMargin: 36
            Layout.preferredHeight: 28
            spacing: 6

            PillButton {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "TIMER"
                active: timerView.activeTab === 0
                customAccent: timerView.accentPink
                onClicked: {
                    customInput.focus = false
                    if (timerView.workspace) timerView.workspace.timerSubTab = 0
                }
            }

            PillButton {
                Layout.fillWidth: true
                Layout.fillHeight: true
                label: "STOPWATCH"
                active: timerView.activeTab === 1
                customAccent: timerView.accentCyan
                onClicked: {
                    customInput.focus = false
                    if (timerView.workspace) timerView.workspace.timerSubTab = 1
                }
            }
        }

        // ---- TAB 0: COUNTDOWN TIMER ----
        ColumnLayout {
            visible: timerView.activeTab === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // Readout Card + Progress Bar
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 112
                radius: 8
                color: "#130b1c"
                border.width: 1
                border.color: timerView.tRunning
                    ? Qt.alpha(timerView.accentCyan, 0.5)
                    : Qt.alpha(timerView.accentPink, 0.3)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignCenter
                        text: timerView.tRunning ? "RUNNING" : (timerView.tRemaining === 0 ? "FINISHED" : "READY")
                        color: timerView.tRunning
                            ? timerView.accentCyan
                            : (timerView.tRemaining === 0 ? timerView.accentPink : timerView.textMuted)
                        font.family: "monospace"
                        font.pixelSize: 10
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        horizontalAlignment: Text.AlignCenter
                        verticalAlignment: Text.AlignVCenter
                        text: timerView.formatTimerText(timerView.tRemaining)
                        color: timerView.tRemaining <= 10 && timerView.tRemaining > 0 && timerView.tRunning
                            ? timerView.accentPink
                            : timerView.accentCyan
                        font.family: "monospace"
                        font.pixelSize: 40
                        font.bold: true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 5
                        radius: 3
                        color: "#281a38"

                        Rectangle {
                            readonly property real ratio: timerView.tTotal > 0
                                ? Math.max(0.0, Math.min(1.0, timerView.tRemaining / timerView.tTotal))
                                : 0.0
                            width: parent.width * ratio
                            height: parent.height
                            radius: 3
                            color: timerView.tRunning ? timerView.accentCyan : timerView.accentPink
                        }
                    }
                }
            }

            // Presets Row
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                spacing: 6

                Repeater {
                    model: [
                        { label: "1m",  sec: 60 },
                        { label: "5m",  sec: 300 },
                        { label: "10m", sec: 600 },
                        { label: "25m", sec: 1500 }
                    ]

                    PillButton {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        label: modelData.label
                        active: timerView.tTotal === modelData.sec && !timerView.tRunning
                        onClicked: {
                            customInput.focus = false
                            if (timerView.workspace) timerView.workspace.setTimerDuration(modelData.sec)
                        }
                    }
                }
            }

            // Custom Steppers + Direct Duration Input
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                spacing: 6

                PillButton {
                    Layout.preferredWidth: 54
                    Layout.fillHeight: true
                    label: "-1m"
                    onClicked: {
                        customInput.focus = false
                        if (timerView.workspace) timerView.workspace.adjustTimerDuration(-60)
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 6
                    color: "#130b1c"
                    border.width: 1
                    border.color: customInput.activeFocus
                        ? timerView.accentCyan
                        : Qt.alpha(timerView.textMuted, 0.25)

                    TextInput {
                        id: customInput
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        horizontalAlignment: TextInput.AlignHCenter
                        color: timerView.textPrimary
                        selectionColor: Qt.alpha(timerView.accentPink, 0.4)
                        font.family: "monospace"
                        font.pixelSize: 11
                        clip: true
                        maximumLength: 10
                        onAccepted: timerView.applyCustomInput()
                        Keys.onEscapePressed: {
                            text = ""
                            focus = false
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: customInput.text === "" && !customInput.activeFocus
                            text: "Custom (mm or mm:ss)"
                            color: timerView.textMuted
                            font.family: "monospace"
                            font.pixelSize: 10
                        }
                    }
                }

                PillButton {
                    Layout.preferredWidth: 54
                    Layout.fillHeight: true
                    label: "+1m"
                    onClicked: {
                        customInput.focus = false
                        if (timerView.workspace) timerView.workspace.adjustTimerDuration(60)
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Start / Pause & Reset
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                spacing: 8

                PillButton {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    primary: true
                    customAccent: timerView.tRunning ? timerView.accentCyan : timerView.accentPink
                    label: timerView.tRunning ? "PAUSE" : (timerView.tRemaining === 0 ? "RESTART" : "START")
                    onClicked: {
                        customInput.focus = false
                        if (timerView.workspace) timerView.workspace.startPauseTimer()
                    }
                }

                PillButton {
                    Layout.preferredWidth: 100
                    Layout.fillHeight: true
                    label: "RESET"
                    onClicked: {
                        customInput.focus = false
                        if (timerView.workspace) timerView.workspace.resetTimer()
                    }
                }
            }
        }

        // ---- TAB 1: STOPWATCH ----
        ColumnLayout {
            visible: timerView.activeTab === 1
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            // Stopwatch Readout
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 92
                radius: 8
                color: "#130b1c"
                border.width: 1
                border.color: timerView.swRunning
                    ? Qt.alpha(timerView.accentCyan, 0.5)
                    : Qt.alpha(timerView.accentPink, 0.3)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignCenter
                        text: timerView.swRunning ? "CHRONOMETER RUNNING" : "CHRONOMETER"
                        color: timerView.swRunning ? timerView.accentCyan : timerView.textMuted
                        font.family: "monospace"
                        font.pixelSize: 10
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        horizontalAlignment: Text.AlignCenter
                        verticalAlignment: Text.AlignVCenter
                        text: timerView.formatStopwatchText(timerView.swElapsed)
                        color: timerView.accentCyan
                        font.family: "monospace"
                        font.pixelSize: 38
                        font.bold: true
                    }
                }
            }

            // Laps List
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 8
                color: "#130b1c"
                border.width: 1
                border.color: Qt.alpha(timerView.textMuted, 0.2)

                ListView {
                    id: lapList
                    anchors.fill: parent
                    anchors.margins: 6
                    clip: true
                    spacing: 4
                    model: timerView.swLaps

                    delegate: Rectangle {
                        required property var modelData
                        width: lapList.width
                        height: 24
                        radius: 4
                        color: timerView.bgSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8

                            Text {
                                text: "#" + String(modelData.index).padStart(2, "0")
                                color: timerView.accentPink
                                font.family: "monospace"
                                font.pixelSize: 11
                                font.bold: true
                            }

                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignCenter
                                text: "+" + timerView.formatStopwatchText(modelData.splitMs)
                                color: timerView.textMuted
                                font.family: "monospace"
                                font.pixelSize: 11
                            }

                            Text {
                                text: timerView.formatStopwatchText(modelData.totalMs)
                                color: timerView.accentCyan
                                font.family: "monospace"
                                font.pixelSize: 11
                                font.bold: true
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: timerView.swLaps.length === 0
                    text: "No laps recorded"
                    color: timerView.textMuted
                    font.family: "monospace"
                    font.pixelSize: 11
                }
            }

            // Stopwatch Controls
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                spacing: 8

                PillButton {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    primary: true
                    customAccent: timerView.swRunning ? timerView.accentCyan : timerView.accentPink
                    label: timerView.swRunning ? "PAUSE" : "START"
                    onClicked: {
                        if (timerView.workspace) timerView.workspace.startPauseStopwatch()
                    }
                }

                PillButton {
                    Layout.preferredWidth: 86
                    Layout.fillHeight: true
                    label: "LAP"
                    onClicked: {
                        if (timerView.workspace) timerView.workspace.recordStopwatchLap()
                    }
                }

                PillButton {
                    Layout.preferredWidth: 86
                    Layout.fillHeight: true
                    label: "RESET"
                    onClicked: {
                        if (timerView.workspace) timerView.workspace.resetStopwatch()
                    }
                }
            }
        }
    }
}
