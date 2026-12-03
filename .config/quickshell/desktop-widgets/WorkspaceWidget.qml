import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

Item {
    id: ctl
    anchors.fill: parent

    property bool locked: true
    property color accentColor: "#ff79c6"
    property color panelColor: "#1a1025"
    property real panelOpacity: 0.95
    property string name: "workspace"

    // Geometry in pixels: startup defaults, changed live by dragging
    property int termX: 1425
    property int termY: 630
    property int termW: 480
    property int termH: 400

    property string monitorName: "DP-1"
    property int screenW: 1920
    property int screenH: 1080
    property string socket: "/tmp/fetch-panel"
    property string fetchConfig: ""

    // Mode state: "menu", "terminal", "calc", "audio", "timer"
    property string mode: "terminal"
    property string lastToolMode: "terminal"
    readonly property bool needsKeyboard: mode === "calc"
        || (mode === "timer" && modeLoader.item !== null && Boolean(modeLoader.item["customInputActive"]))

    // Persistent countdown timer & stopwatch state
    property bool timerRunning: false
    property int timerRemainingSec: 300
    property int timerTotalSec: 300
    property double timerEndMs: 0

    property bool stopwatchRunning: false
    property int stopwatchElapsedMs: 0
    property double stopwatchLastTickMs: 0
    property var stopwatchLaps: []
    property int timerSubTab: 0

    readonly property int gripSize: 22
    readonly property int cornerInset: 3
    property bool movePending: false
    property bool sizePending: false
    readonly property bool dirty: movePending || sizePending

    property alias panelFrame: panelFrame
    property alias modeButton: modeButton
    property alias editFrame: editFrame

    function selectMode(nextMode) {
        if (nextMode !== "menu") {
            lastToolMode = nextMode
        }
        mode = nextMode
    }

    function clamp(v, lo, hi) {
        return Math.max(lo, Math.min(hi, v))
    }

    function logState() {
        console.log(name + " -> x:", Math.round(termX), "y:", Math.round(termY),
                    "w:", Math.round(termW), "h:", Math.round(termH))
    }

    function marginArgs() {
        return [
            "margin-left=" + Math.round(termX + cornerInset),
            "margin-top=" + Math.round(termY + cornerInset),
            "margin-right=" + Math.round(screenW - termX - termW + cornerInset),
            "margin-bottom=" + Math.round(screenH - termY - termH + cornerInset)
        ]
    }

    function apply() {
        if (mover.running || !dirty) return
        let args = [
            "kitten", "@", "--to=unix:" + socket,
            "resize-os-window", "--action=os-panel", "--incremental"
        ]
        args = args.concat(marginArgs())
        if (sizePending) {
            args.push(
                "columns=" + Math.round(termW - cornerInset * 2) + "px",
                "lines=" + Math.round(termH - cornerInset * 2) + "px"
            )
        }
        movePending = false
        sizePending = false
        mover.command = args
        mover.running = true
    }

    // ---- Timer & Stopwatch Control Helpers ----
    function formatTimer(sec) {
        const s = Math.max(0, Math.floor(sec))
        const hrs = Math.floor(s / 3600)
        const mins = Math.floor((s % 3600) / 60)
        const rem = s % 60
        if (hrs > 0) {
            return String(hrs).padStart(2, "0") + ":"
                + String(mins).padStart(2, "0") + ":"
                + String(rem).padStart(2, "0")
        }
        return String(mins).padStart(2, "0") + ":" + String(rem).padStart(2, "0")
    }

    function formatStopwatch(ms) {
        const clamped = Math.max(0, Math.floor(ms))
        const totalDeci = Math.floor(clamped / 100)
        const deci = totalDeci % 10
        const totalSec = Math.floor(totalDeci / 10)
        const sec = totalSec % 60
        const min = Math.floor(totalSec / 60)
        return String(min).padStart(2, "0") + ":" + String(sec).padStart(2, "0") + "." + String(deci)
    }

    function startPauseTimer() {
        if (timerRunning) {
            timerRemainingSec = Math.max(0, Math.ceil((timerEndMs - Date.now()) / 1000))
            timerRunning = false
            return
        }
        if (timerRemainingSec <= 0) {
            timerRemainingSec = timerTotalSec > 0 ? timerTotalSec : 300
        }
        timerEndMs = Date.now() + timerRemainingSec * 1000
        timerRunning = true
    }

    function resetTimer() {
        timerRunning = false
        timerRemainingSec = timerTotalSec
    }

    function setTimerDuration(seconds) {
        const clamped = Math.max(1, Math.floor(seconds))
        timerRunning = false
        timerTotalSec = clamped
        timerRemainingSec = clamped
    }

    function adjustTimerDuration(deltaSeconds) {
        if (timerRunning) {
            const remaining = Math.max(1, timerRemainingSec + deltaSeconds)
            timerRemainingSec = remaining
            timerTotalSec = Math.max(timerTotalSec, remaining)
            timerEndMs = Date.now() + remaining * 1000
            return
        }
        const next = Math.max(60, timerTotalSec + deltaSeconds)
        timerTotalSec = next
        timerRemainingSec = next
    }

    function startPauseStopwatch() {
        const now = Date.now()
        if (stopwatchRunning) {
            stopwatchElapsedMs += Math.max(0, Math.round(now - stopwatchLastTickMs))
            stopwatchRunning = false
            return
        }
        stopwatchLastTickMs = now
        stopwatchRunning = true
    }

    function recordStopwatchLap() {
        let total = stopwatchElapsedMs
        if (stopwatchRunning) {
            const now = Date.now()
            total += Math.max(0, Math.round(now - stopwatchLastTickMs))
            stopwatchElapsedMs = total
            stopwatchLastTickMs = now
        }
        if (total <= 0 && stopwatchLaps.length === 0) return
        const prevTotal = stopwatchLaps.length > 0 ? stopwatchLaps[0].totalMs : 0
        const split = Math.max(0, total - prevTotal)
        const nextLaps = [{
            index: stopwatchLaps.length + 1,
            splitMs: split,
            totalMs: total
        }].concat(stopwatchLaps)
        stopwatchLaps = nextLaps
    }

    function resetStopwatch() {
        stopwatchRunning = false
        stopwatchElapsedMs = 0
        stopwatchLaps = []
    }

    Timer {
        id: backgroundClock
        interval: ctl.stopwatchRunning ? 50 : 250
        repeat: true
        running: ctl.timerRunning || ctl.stopwatchRunning
        onTriggered: {
            const now = Date.now()
            if (ctl.timerRunning) {
                const rem = Math.max(0, Math.ceil((ctl.timerEndMs - now) / 1000))
                ctl.timerRemainingSec = rem
                if (rem <= 0) {
                    ctl.timerRunning = false
                    ctl.timerRemainingSec = 0
                    Quickshell.execDetached(["notify-send", "Timer Finished", "Your desktop timer has ended."])
                }
            }
            if (ctl.stopwatchRunning) {
                const delta = Math.max(0, Math.round(now - ctl.stopwatchLastTickMs))
                ctl.stopwatchElapsedMs += delta
                ctl.stopwatchLastTickMs = now
            }
        }
    }

    Process {
        id: term
    }

    Process {
        id: mover
    }

    Component.onCompleted: {
        term.command = [
            "kitten", "panel",
            "--edge=none", "--layer=background",
            "--output-name=" + monitorName,
            "--lines=" + (termH - cornerInset * 2) + "px",
            "--columns=" + (termW - cornerInset * 2) + "px",
            "--margin-left=" + (termX + cornerInset),
            "--margin-top=" + (termY + cornerInset),
            "--margin-right=" + (screenW - termX - termW + cornerInset),
            "--margin-bottom=" + (screenH - termY - termH + cornerInset),
            "--focus-policy=on-demand",
            "-o", "background_opacity=" + panelOpacity,
            "-o", "background=" + panelColor,
            "-o", "allow_remote_control=socket-only",
            "--listen-on=unix:" + socket,
            "fish", "-C", [
                "functions -e __dualfetch_resize __dualfetch_mark_dirty __switch_to_narrow_fetch",
                "set -g __panel_safe 1",
                "function __panel_fetch",
                "printf '\\033_Ga=d\\033%s\\033[H\\033[2J\\033[3J' \\\\",
                "command fastfetch -c " + fetchConfig,
                "echo -e 'Welcome ~home! (˶˃ ᵕ ˂˶) .ᐟ.ᐟ'",
                "end",
                "function __panel_resize --on-signal WINCH",
                "test $__panel_safe = 1; and __panel_fetch; and commandline -f repaint",
                "end",
                "function __panel_mark_dirty --on-event fish_preexec",
                "set -g __panel_safe 0",
                "end",
                "function fish_greeting",
                "__panel_fetch",
                "end"
            ].join("; ")
        ]
        term.running = true
    }

    Timer {
        interval: 40
        repeat: true
        running: ctl.dirty
        onTriggered: ctl.apply()
    }

    // Main Panel Frame (transparent over live Kitty in terminal mode, opaque otherwise)
    Rectangle {
        id: panelFrame
        x: ctl.termX
        y: ctl.termY
        width: ctl.termW
        height: ctl.termH
        radius: 8
        color: ctl.mode === "terminal" ? "transparent" : Qt.alpha(ctl.panelColor, 1.0)
        border.width: 3
        border.color: ctl.accentColor

        Item {
            id: contentArea
            anchors.fill: parent
            anchors.margins: ctl.cornerInset + 10
            visible: ctl.mode !== "terminal"

            // ---- MODE 1: MENU HUB ----
            ColumnLayout {
                anchors.fill: parent
                visible: ctl.mode === "menu"
                spacing: 10

                // Header (leave right margin for persistent modeButton)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.rightMargin: 36
                    Layout.preferredHeight: 24

                    Text {
                        text: "// MINI WORKSPACE"
                        color: ctl.accentColor
                        font.family: "monospace"
                        font.pixelSize: 13
                        font.bold: true
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: ctl.timerRunning || ctl.stopwatchRunning
                        Layout.preferredWidth: liveBadgeText.implicitWidth + 12
                        Layout.preferredHeight: 20
                        radius: 5
                        color: Qt.alpha("#8be9fd", 0.16)
                        border.width: 1
                        border.color: Qt.alpha("#8be9fd", 0.5)

                        Text {
                            id: liveBadgeText
                            anchors.centerIn: parent
                            text: ctl.timerRunning
                                ? ("⏱ " + ctl.formatTimer(ctl.timerRemainingSec))
                                : ("⏱ " + ctl.formatStopwatch(ctl.stopwatchElapsedMs))
                            color: "#8be9fd"
                            font.family: "monospace"
                            font.pixelSize: 10
                            font.bold: true
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 2
                    rowSpacing: 10
                    columnSpacing: 10

                    Repeater {
                        model: [
                            {
                                modeKey: "terminal",
                                icon: ">_",
                                title: "Terminal",
                                desc: "Kitty + Fastfetch",
                                accent: "#ff79c6"
                            },
                            {
                                modeKey: "calc",
                                icon: "±=",
                                title: "Calculator",
                                desc: "Keyboard & Mouse",
                                accent: "#8be9fd"
                            },
                            {
                                modeKey: "audio",
                                icon: "♫",
                                title: "Audio Mixer",
                                desc: "PipeWire Streams",
                                accent: "#ff79c6"
                            },
                            {
                                modeKey: "timer",
                                icon: "⏱",
                                title: "Timer / Watch",
                                desc: "Countdown & Laps",
                                accent: "#8be9fd"
                            }
                        ]

                        Rectangle {
                            id: menuCard
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 8

                            readonly property bool hovered: cardMouse.containsMouse
                            readonly property bool wasLast: ctl.lastToolMode === modelData.modeKey

                            color: hovered ? "#36234b" : "#281a38"
                            border.width: wasLast || hovered ? 2 : 1
                            border.color: hovered
                                ? modelData.accent
                                : (wasLast ? Qt.alpha(modelData.accent, 0.7) : Qt.alpha("#b4a7c7", 0.2))

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true

                                    Rectangle {
                                        Layout.preferredWidth: 36
                                        Layout.preferredHeight: 32
                                        radius: 6
                                        color: "#1a1025"
                                        border.width: 1
                                        border.color: Qt.alpha(menuCard.modelData.accent, 0.5)

                                        Text {
                                            anchors.centerIn: parent
                                            text: menuCard.modelData.icon
                                            color: menuCard.modelData.accent
                                            font.family: "monospace"
                                            font.pixelSize: 15
                                            font.bold: true
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    Text {
                                        visible: menuCard.wasLast
                                        text: "ACTIVE"
                                        color: menuCard.modelData.accent
                                        font.family: "monospace"
                                        font.pixelSize: 9
                                        font.bold: true
                                    }
                                }

                                Item { Layout.fillHeight: true }

                                Text {
                                    Layout.fillWidth: true
                                    text: menuCard.modelData.title
                                    color: "#f8f8f2"
                                    font.family: "monospace"
                                    font.pixelSize: 14
                                    font.bold: true
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: {
                                        if (menuCard.modelData.modeKey === "timer") {
                                            if (ctl.timerRunning) return "Timer: " + ctl.formatTimer(ctl.timerRemainingSec)
                                            if (ctl.stopwatchRunning) return "Watch: " + ctl.formatStopwatch(ctl.stopwatchElapsedMs)
                                        }
                                        return menuCard.modelData.desc
                                    }
                                    color: (menuCard.modelData.modeKey === "timer" && (ctl.timerRunning || ctl.stopwatchRunning))
                                        ? "#8be9fd"
                                        : "#b4a7c7"
                                    font.family: "monospace"
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: cardMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ctl.selectMode(menuCard.modelData.modeKey)
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignRight
                    text: "Click ✕ to resume " + ctl.lastToolMode.toUpperCase()
                    color: "#b4a7c7"
                    font.family: "monospace"
                    font.pixelSize: 10
                }
            }

            // ---- MODES 3, 4, 5: LAZY LOADED TOOL VIEWS ----
            Loader {
                id: modeLoader
                anchors.fill: parent
                active: ctl.mode !== "terminal" && ctl.mode !== "menu"
                visible: active
                source: {
                    if (ctl.mode === "calc") return Qt.resolvedUrl("CalcView.qml")
                    if (ctl.mode === "audio") return Qt.resolvedUrl("AudioView.qml")
                    if (ctl.mode === "timer") return Qt.resolvedUrl("TimerView.qml")
                    return ""
                }
                onLoaded: {
                    if (item && ctl.mode === "timer") {
                        item.workspace = ctl
                    }
                }
            }
        }
    }

    // Unlocked Drag Frame
    Rectangle {
        id: editFrame
        z: 10
        visible: !ctl.locked
        x: ctl.termX
        y: ctl.termY
        width: ctl.termW
        height: ctl.termH
        radius: 8
        color: Qt.alpha(ctl.accentColor, 0.15)
        border.width: 3
        border.color: Qt.alpha(ctl.accentColor, 0.8)

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.SizeAllCursor
            property real startMouseX: 0
            property real startMouseY: 0
            property real startX: 0
            property real startY: 0
            onPressed: mouse => {
                const p = mapToItem(ctl, mouse.x, mouse.y)
                startMouseX = p.x
                startMouseY = p.y
                startX = ctl.termX
                startY = ctl.termY
            }
            onPositionChanged: mouse => {
                if (!pressed) return
                const p = mapToItem(ctl, mouse.x, mouse.y)
                ctl.termX = ctl.clamp(startX + p.x - startMouseX, 0, ctl.width - ctl.termW)
                ctl.termY = ctl.clamp(startY + p.y - startMouseY, 0, ctl.height - ctl.termH)
                ctl.movePending = true
            }
            onReleased: ctl.logState()
        }
    }

    // Unlocked Corner Resize Handles
    Repeater {
        model: [
            { left: true, top: true },
            { left: false, top: true },
            { left: true, top: false },
            { left: false, top: false }
        ]

        Rectangle {
            id: handle
            z: 15
            required property var modelData
            visible: !ctl.locked
            x: modelData.left ? ctl.termX : ctl.termX + ctl.termW - ctl.gripSize
            y: modelData.top ? ctl.termY : ctl.termY + ctl.termH - ctl.gripSize
            width: ctl.gripSize
            height: ctl.gripSize
            radius: 6
            color: Qt.alpha(ctl.accentColor, 0.6)

            MouseArea {
                anchors.fill: parent
                preventStealing: true
                cursorShape: handle.modelData.left === handle.modelData.top
                    ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                property real startMouseX: 0
                property real startMouseY: 0
                property real startX: 0
                property real startY: 0
                property real startW: 0
                property real startH: 0
                onPressed: mouse => {
                    const p = mapToItem(ctl, mouse.x, mouse.y)
                    startMouseX = p.x
                    startMouseY = p.y
                    startX = ctl.termX
                    startY = ctl.termY
                    startW = ctl.termW
                    startH = ctl.termH
                }
                onPositionChanged: mouse => {
                    if (!pressed) return
                    const p = mapToItem(ctl, mouse.x, mouse.y)
                    const dx = p.x - startMouseX
                    const dy = p.y - startMouseY
                    if (handle.modelData.left) {
                        const w = ctl.clamp(startW - dx, 240, startX + startW)
                        ctl.termX = startX + startW - w
                        ctl.termW = w
                    } else {
                        ctl.termW = ctl.clamp(startW + dx, 240, ctl.width - startX)
                    }
                    if (handle.modelData.top) {
                        const h = ctl.clamp(startH - dy, 200, startY + startH)
                        ctl.termY = startY + startH - h
                        ctl.termH = h
                    } else {
                        ctl.termH = ctl.clamp(startH + dy, 200, ctl.height - startY)
                    }
                    ctl.movePending = true
                    ctl.sizePending = true
                }
                onReleased: ctl.logState()
            }
        }
    }

    // Persistent Top-Right Mode Switch Pill (above views and resize overlays)
    Rectangle {
        id: modeButton
        z: 20
        x: ctl.termX + ctl.termW - width - 10
        y: ctl.termY + 10
        width: 30
        height: 26
        radius: 6
        color: modeBtnMouse.containsMouse ? "#36234b" : "#281a38"
        border.width: 1
        border.color: ctl.mode === "menu" ? "#8be9fd" : ctl.accentColor

        Text {
            anchors.centerIn: parent
            text: ctl.mode === "menu" ? "✕" : "☰"
            color: ctl.mode === "menu" ? "#8be9fd" : ctl.accentColor
            font.family: "monospace"
            font.pixelSize: 13
            font.bold: true
        }

        Rectangle {
            visible: (ctl.timerRunning || ctl.stopwatchRunning) && ctl.mode !== "timer"
            width: 6
            height: 6
            radius: 3
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.margins: 3
            color: "#8be9fd"
        }

        MouseArea {
            id: modeBtnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (ctl.mode === "menu") {
                    ctl.selectMode(ctl.lastToolMode)
                } else {
                    ctl.selectMode("menu")
                }
            }
        }
    }
}
