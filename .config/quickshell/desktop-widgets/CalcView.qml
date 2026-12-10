import QtQuick
import QtQuick.Layouts
import Quickshell

FocusScope {
    id: calcView
    focus: true

    readonly property color bgSurface: "#281a38"
    readonly property color bgSurfaceHover: "#36234b"
    readonly property color bgAccent: "#ff79c6"
    readonly property color bgOperator: "#311e46"
    readonly property color bgOperatorHover: "#42295e"
    readonly property color textPrimary: "#f8f8f2"
    readonly property color textMuted: "#b4a7c7"
    readonly property color textCyan: "#8be9fd"
    readonly property color textError: "#ff5555"

    property string expression: ""
    property string displayValue: "0"
    property string livePreview: ""
    property string lastExpression: ""
    property string preEvalExpression: ""
    property bool justEvaluated: false
    property bool hasError: false
    property string headerNotice: ""
    property string flashedAction: ""

    property var undoStack: []
    readonly property int maxUndoSteps: 100

    Component.onCompleted: forceActiveFocus()

    Timer {
        id: noticeTimer
        interval: 1100
        onTriggered: calcView.headerNotice = ""
    }

    Timer {
        id: flashTimer
        interval: 100
        onTriggered: calcView.flashedAction = ""
    }

    function showNotice(label) {
        headerNotice = label
        noticeTimer.restart()
    }

    function flashButton(action) {
        flashedAction = action
        flashTimer.restart()
    }

    function snapshotState() {
        return {
            expression: expression,
            displayValue: displayValue,
            livePreview: livePreview,
            lastExpression: lastExpression,
            preEvalExpression: preEvalExpression,
            justEvaluated: justEvaluated,
            hasError: hasError
        }
    }

    function statesEqual(a, b) {
        return a.expression === b.expression &&
               a.displayValue === b.displayValue &&
               a.livePreview === b.livePreview &&
               a.lastExpression === b.lastExpression &&
               a.preEvalExpression === b.preEvalExpression &&
               a.justEvaluated === b.justEvaluated &&
               a.hasError === b.hasError
    }

    function runUndoable(fn) {
        const before = snapshotState()
        fn()
        const after = snapshotState()
        if (!statesEqual(before, after)) {
            const nextStack = undoStack.slice(-maxUndoSteps + 1)
            nextStack.push(before)
            undoStack = nextStack
        }
    }

    function undo() {
        if (undoStack.length === 0) return
        const prev = undoStack[undoStack.length - 1]
        undoStack = undoStack.slice(0, -1)
        expression = prev.expression
        displayValue = prev.displayValue
        livePreview = prev.livePreview
        lastExpression = prev.lastExpression
        preEvalExpression = prev.preEvalExpression
        justEvaluated = prev.justEvaluated
        hasError = prev.hasError
        showNotice("UNDO ↩")
    }

    function isOperator(ch) {
        return ch === "+" || ch === "-" || ch === "*" || ch === "/"
    }

    function prettyExpression(raw) {
        return raw
            .replace(/\*/g, "×")
            .replace(/\//g, "÷")
            .replace(/-/g, "−")
    }

    function formatNumber(num) {
        if (!isFinite(num) || isNaN(num)) return null
        if (Math.abs(num) < 1e-12) return "0"
        const rounded = Number(num.toPrecision(14))
        return rounded.toString()
    }

    function autoCloseParens(raw) {
        let openCount = 0
        for (let i = 0; i < raw.length; i++) {
            if (raw[i] === "(") openCount++
            else if (raw[i] === ")") openCount--
        }
        if (openCount <= 0) return raw
        return raw + ")".repeat(openCount)
    }

    function normalizeImplicitMultiplication(raw) {
        return raw
            .replace(/\)\(/g, ")*(")
            .replace(/([0-9)%])\(/g, "$1*(")
            .replace(/([)%])([0-9.])/g, "$1*$2")
    }

    // Safe recursive-descent arithmetic parser (no eval)
    function evaluateExpression(raw, allowAutoClose) {
        let cleaned = raw.replace(/[^0-9+\-*/%.()]/g, "")
        if (cleaned.length === 0) return null

        if (allowAutoClose) {
            cleaned = autoCloseParens(cleaned)
        }
        cleaned = normalizeImplicitMultiplication(cleaned)

        let pos = 0

        function peek() {
            return pos < cleaned.length ? cleaned[pos] : ""
        }

        function consume() {
            return cleaned[pos++]
        }

        function parseExpression() {
            let left = parseTerm()
            if (left === null) return null
            while (peek() === "+" || peek() === "-") {
                const op = consume()
                const right = parseTerm()
                if (right === null) return null
                left = op === "+" ? left + right : left - right
            }
            return left
        }

        function parseTerm() {
            let left = parseFactor()
            if (left === null) return null
            while (peek() === "*" || peek() === "/") {
                const op = consume()
                const right = parseFactor()
                if (right === null) return null
                if (op === "*") {
                    left = left * right
                } else {
                    if (right === 0) return NaN
                    left = left / right
                }
            }
            return left
        }

        function parseFactor() {
            const ch = peek()
            let val = null
            if (ch === "+" || ch === "-") {
                consume()
                val = parseFactor()
                if (val === null) return null
                val = ch === "-" ? -val : val
            } else if (ch === "(") {
                consume()
                val = parseExpression()
                if (val === null || peek() !== ")") return null
                consume()
            } else {
                val = parseNumber()
            }

            if (val === null) return null

            // Postfix percentage operator (e.g. 50% -> 0.5, 200 * 10% -> 20)
            while (peek() === "%") {
                consume()
                val = val / 100
            }
            return val
        }

        function parseNumber() {
            const start = pos
            let seenDot = false
            while (pos < cleaned.length) {
                const c = cleaned[pos]
                if (c >= "0" && c <= "9") {
                    pos++
                } else if (c === "." && !seenDot) {
                    seenDot = true
                    pos++
                } else {
                    break
                }
            }
            if (pos === start) return null
            const token = cleaned.slice(start, pos)
            if (token === ".") return null
            const num = Number(token)
            return isNaN(num) ? null : num
        }

        const result = parseExpression()
        if (result === null || pos !== cleaned.length) return null
        return result
    }

    function updateLivePreview() {
        hasError = false
        if (expression.length === 0) {
            displayValue = "0"
            livePreview = ""
            return
        }

        displayValue = prettyExpression(expression)

        // Trim incomplete trailing operators only for the non-intrusive preview
        let previewSource = expression.replace(/[+\-*/(]+$/, "")
        if (previewSource.length === 0) {
            livePreview = ""
            return
        }

        const val = evaluateExpression(previewSource, true)
        if (val === null) {
            livePreview = ""
            return
        }

        const formatted = formatNumber(val)
        if (formatted === null || formatted === previewSource) {
            livePreview = ""
        } else {
            livePreview = formatted
        }
    }

    function clearAll() {
        expression = ""
        lastExpression = ""
        preEvalExpression = ""
        displayValue = "0"
        livePreview = ""
        justEvaluated = false
        hasError = false
    }

    function backspace() {
        if (justEvaluated) {
            justEvaluated = false
            hasError = false
            lastExpression = ""
            if (preEvalExpression.length > 0) {
                expression = preEvalExpression
                preEvalExpression = ""
                updateLivePreview()
                return
            }
        }
        if (hasError) {
            clearAll()
            return
        }
        if (expression.length > 0) {
            expression = expression.slice(0, -1)
        }
        updateLivePreview()
    }

    function currentNumberSegment() {
        let i = expression.length - 1
        while (i >= 0 && ((expression[i] >= "0" && expression[i] <= "9") || expression[i] === ".")) {
            i--
        }
        return expression.slice(i + 1)
    }

    function insertSmartParen() {
        if (hasError || justEvaluated) {
            expression = "("
            lastExpression = ""
            preEvalExpression = ""
            justEvaluated = false
            hasError = false
            updateLivePreview()
            return
        }

        let openCount = 0
        for (let i = 0; i < expression.length; i++) {
            if (expression[i] === "(") openCount++
            else if (expression[i] === ")") openCount--
        }

        const last = expression.length > 0 ? expression[expression.length - 1] : ""
        const canClose = openCount > 0 && ((last >= "0" && last <= "9") || last === ")" || last === "%")
        expression += canClose ? ")" : "("
        updateLivePreview()
    }

    function appendToken(token) {
        if (hasError) {
            expression = ""
            preEvalExpression = ""
            hasError = false
        }

        if (token === "PAREN") {
            insertSmartParen()
            return
        }

        if (token === ".") {
            if (justEvaluated) {
                expression = "0."
                lastExpression = ""
                preEvalExpression = ""
                justEvaluated = false
                updateLivePreview()
                return
            }
            const seg = currentNumberSegment()
            if (seg.indexOf(".") !== -1) return
            if (seg.length === 0) {
                expression += "0."
            } else {
                expression += "."
            }
            updateLivePreview()
            return
        }

        if (token === "%") {
            if (justEvaluated) {
                const base = (displayValue !== "Error") ? displayValue : "0"
                expression = base + "%"
                lastExpression = ""
                preEvalExpression = ""
                justEvaluated = false
                updateLivePreview()
                return
            }
            const last = expression.length > 0 ? expression[expression.length - 1] : ""
            if ((last >= "0" && last <= "9") || last === ")" || last === "%") {
                expression += "%"
                updateLivePreview()
            }
            return
        }

        if (isOperator(token)) {
            if (justEvaluated) {
                const base = (displayValue !== "Error") ? displayValue : "0"
                expression = base + token
                lastExpression = ""
                preEvalExpression = ""
                justEvaluated = false
                updateLivePreview()
                return
            }
            if (expression.length === 0) {
                if (token === "-") {
                    expression = "-"
                    updateLivePreview()
                }
                return
            }
            const last = expression[expression.length - 1]
            if (isOperator(last)) {
                if (token === "-" && last !== "-") {
                    expression += token
                } else if (expression.length > 1 || last !== "-") {
                    expression = expression.slice(0, -1) + token
                }
            } else if (last !== "(" || token === "-") {
                expression += token
            }
            updateLivePreview()
            return
        }

        if (token === "(" || token === ")") {
            if (justEvaluated) {
                expression = token === "(" ? "(" : ""
                lastExpression = ""
                preEvalExpression = ""
                justEvaluated = false
            } else {
                expression += token
            }
            updateLivePreview()
            return
        }

        // Digit (0-9)
        if (justEvaluated) {
            expression = token
            lastExpression = ""
            preEvalExpression = ""
            justEvaluated = false
        } else {
            const seg = currentNumberSegment()
            if (seg === "0") {
                expression = expression.slice(0, -1) + token
            } else {
                expression += token
            }
        }
        updateLivePreview()
    }

    function commitEquals() {
        if (expression.length === 0 || justEvaluated) return
        const closedExpr = autoCloseParens(expression)
        const val = evaluateExpression(closedExpr, false)
        if (val === null) {
            hasError = true
            livePreview = ""
            displayValue = "Error"
            return
        }
        const formatted = formatNumber(val)
        if (formatted === null) {
            hasError = true
            livePreview = ""
            displayValue = "Error"
            preEvalExpression = closedExpr
            lastExpression = prettyExpression(closedExpr) + " ="
            expression = ""
            justEvaluated = true
            return
        }
        preEvalExpression = closedExpr
        lastExpression = prettyExpression(closedExpr) + " ="
        livePreview = ""
        displayValue = formatted
        expression = formatted
        justEvaluated = true
        hasError = false
    }

    function copyResult() {
        if (hasError) return
        const target = justEvaluated
            ? displayValue
            : (livePreview.length > 0 ? livePreview : (expression.length > 0 ? expression : "0"))
        Quickshell.execDetached(["wl-copy", target])
        showNotice("COPIED ✓")
    }

    function handleButton(action) {
        calcView.forceActiveFocus()
        flashButton(action)
        runUndoable(() => {
            if (action === "C") {
                clearAll()
            } else if (action === "BKSP") {
                backspace()
            } else if (action === "=") {
                commitEquals()
            } else {
                appendToken(action)
            }
        })
    }

    Keys.onPressed: event => {
        if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Z) {
            undo()
            event.accepted = true
            return
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C) {
            copyResult()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Delete) {
            flashButton("C")
            runUndoable(() => clearAll())
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Backspace) {
            flashButton("BKSP")
            runUndoable(() => backspace())
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Equal) {
            flashButton("=")
            runUndoable(() => commitEquals())
            event.accepted = true
            return
        }
        const txt = event.text === "," ? "." : event.text
        if (txt === "c" || txt === "C") {
            flashButton("C")
            runUndoable(() => clearAll())
            event.accepted = true
            return
        }
        if (txt === "(" || txt === ")") {
            flashButton("PAREN")
            runUndoable(() => appendToken(txt))
            event.accepted = true
            return
        }
        if (/^[0-9+\-*/%.]$/.test(txt)) {
            flashButton(txt)
            runUndoable(() => appendToken(txt))
            event.accepted = true
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Header + Readout Box (click to copy result)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 92
            radius: 8
            color: readoutMouse.containsMouse ? "#180e24" : "#130b1c"
            border.width: 1
            border.color: calcView.headerNotice.length > 0
                ? calcView.textCyan
                : Qt.alpha(calcView.bgAccent, 0.35)

            MouseArea {
                id: readoutMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    calcView.forceActiveFocus()
                    calcView.copyResult()
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                spacing: 2

                // Top row leaves right margin for persistent modeButton
                RowLayout {
                    Layout.fillWidth: true
                    Layout.rightMargin: 36
                    spacing: 8

                    Text {
                        text: calcView.headerNotice.length > 0 ? calcView.headerNotice : "CALCULATOR"
                        color: calcView.headerNotice.length > 0 ? calcView.textCyan : calcView.bgAccent
                        font.family: "monospace"
                        font.pixelSize: 10
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        text: {
                            if (calcView.justEvaluated) return calcView.lastExpression
                            if (calcView.livePreview.length > 0) return "= " + calcView.livePreview
                            return ""
                        }
                        color: calcView.justEvaluated ? calcView.textMuted : Qt.alpha(calcView.textCyan, 0.8)
                        font.family: "monospace"
                        font.pixelSize: 12
                        elide: Text.ElideLeft
                    }
                }

                Text {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignBottom
                    text: calcView.displayValue
                    color: calcView.hasError
                        ? calcView.textError
                        : (calcView.justEvaluated ? calcView.textCyan : calcView.textPrimary)
                    font.family: "monospace"
                    font.pixelSize: {
                        const len = calcView.displayValue.length
                        if (len > 18) return 18
                        if (len > 13) return 22
                        return 28
                    }
                    font.bold: true
                    elide: Text.ElideLeft
                }
            }
        }

        // Keypad Grid (5x4)
        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 4
            rowSpacing: 6
            columnSpacing: 6

            Repeater {
                model: [
                    { label: "C",  action: "C",     kind: "clear" },
                    { label: "⌫",  action: "BKSP",  kind: "util" },
                    { label: "%",  action: "%",     kind: "op" },
                    { label: "÷",  action: "/",     kind: "op" },

                    { label: "7",  action: "7",     kind: "num" },
                    { label: "8",  action: "8",     kind: "num" },
                    { label: "9",  action: "9",     kind: "num" },
                    { label: "×",  action: "*",     kind: "op" },

                    { label: "4",  action: "4",     kind: "num" },
                    { label: "5",  action: "5",     kind: "num" },
                    { label: "6",  action: "6",     kind: "num" },
                    { label: "−",  action: "-",     kind: "op" },

                    { label: "1",  action: "1",     kind: "num" },
                    { label: "2",  action: "2",     kind: "num" },
                    { label: "3",  action: "3",     kind: "num" },
                    { label: "+",  action: "+",     kind: "op" },

                    { label: "()", action: "PAREN", kind: "util" },
                    { label: "0",  action: "0",     kind: "num" },
                    { label: ".",  action: ".",     kind: "num" },
                    { label: "=",  action: "=",     kind: "eq" }
                ]

                Rectangle {
                    id: btn
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 7

                    readonly property bool hovered: btnMouse.containsMouse
                    readonly property bool activePress: btnMouse.pressed || calcView.flashedAction === modelData.action

                    color: {
                        if (modelData.kind === "eq") {
                            return activePress ? Qt.darker(calcView.bgAccent, 1.2)
                                : (hovered ? Qt.lighter(calcView.bgAccent, 1.1) : calcView.bgAccent)
                        }
                        if (modelData.kind === "op" || modelData.kind === "clear") {
                            return activePress ? calcView.bgOperatorHover
                                : (hovered ? calcView.bgOperatorHover : calcView.bgOperator)
                        }
                        return activePress ? calcView.bgSurfaceHover
                            : (hovered ? calcView.bgSurfaceHover : calcView.bgSurface)
                    }

                    border.width: 1
                    border.color: {
                        if (modelData.kind === "eq") return calcView.bgAccent
                        if (modelData.kind === "clear") return Qt.alpha(calcView.bgAccent, 0.5)
                        if (modelData.kind === "op") return Qt.alpha(calcView.textCyan, 0.3)
                        return Qt.alpha(calcView.textMuted, 0.16)
                    }

                    Text {
                        anchors.centerIn: parent
                        text: btn.modelData.label
                        font.family: "monospace"
                        font.pixelSize: btn.modelData.kind === "eq" ? 18 : 16
                        font.bold: btn.modelData.kind !== "num"
                        color: {
                            if (btn.modelData.kind === "eq") return "#1a1025"
                            if (btn.modelData.kind === "clear") return calcView.bgAccent
                            if (btn.modelData.kind === "op") return calcView.textCyan
                            if (btn.modelData.kind === "util") return calcView.textMuted
                            return calcView.textPrimary
                        }
                    }

                    MouseArea {
                        id: btnMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: calcView.handleButton(btn.modelData.action)
                    }
                }
            }
        }
    }
}