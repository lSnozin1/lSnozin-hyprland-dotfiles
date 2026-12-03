import QtQuick
import QtQuick.Layouts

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
    property string lastExpression: ""
    property bool justEvaluated: false
    property bool hasError: false

    Component.onCompleted: forceActiveFocus()

    function isOperator(ch) {
        return ch === "+" || ch === "-" || ch === "*" || ch === "/" || ch === "%"
    }

    function formatNumber(num) {
        if (!isFinite(num) || isNaN(num)) return null
        if (Math.abs(num) < 1e-12) return "0"
        const rounded = Number(num.toPrecision(12))
        return rounded.toString()
    }

    // Safe recursive-descent arithmetic parser (no eval)
    function evaluateExpression(raw) {
        const cleaned = raw.replace(/[^0-9+\-*/%.()]/g, "")
        if (cleaned.length === 0) return null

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
            while (peek() === "*" || peek() === "/" || peek() === "%") {
                const op = consume()
                const right = parseFactor()
                if (right === null) return null
                if (op === "*") {
                    left = left * right
                } else if (op === "/") {
                    if (right === 0) return NaN
                    left = left / right
                } else {
                    if (right === 0) return NaN
                    left = left % right
                }
            }
            return left
        }

        function parseFactor() {
            const ch = peek()
            if (ch === "+" || ch === "-") {
                consume()
                const val = parseFactor()
                if (val === null) return null
                return ch === "-" ? -val : val
            }
            if (ch === "(") {
                consume()
                const inner = parseExpression()
                if (inner === null || peek() !== ")") return null
                consume()
                return inner
            }
            return parseNumber()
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
            return
        }
        const val = evaluateExpression(expression)
        if (val === null) {
            displayValue = expression
            return
        }
        const formatted = formatNumber(val)
        if (formatted === null) {
            displayValue = "Error"
            hasError = true
        } else {
            displayValue = formatted
        }
    }

    function clearAll() {
        expression = ""
        lastExpression = ""
        displayValue = "0"
        justEvaluated = false
        hasError = false
    }

    function backspace() {
        if (justEvaluated) {
            expression = ""
            lastExpression = ""
            displayValue = "0"
            justEvaluated = false
            hasError = false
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

    function appendToken(token) {
        hasError = false
        if (token === ".") {
            if (justEvaluated) {
                expression = "0."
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

        if (isOperator(token)) {
            if (justEvaluated) {
                const base = (displayValue !== "Error") ? displayValue : "0"
                expression = base + token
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
            } else {
                expression += token
            }
            updateLivePreview()
            return
        }

        if (token === "(" || token === ")") {
            if (justEvaluated) {
                expression = token === "(" ? "(" : ""
                justEvaluated = false
            } else {
                expression += token
            }
            updateLivePreview()
            return
        }

        // Digit
        if (justEvaluated) {
            expression = token
            justEvaluated = false
        } else {
            expression += token
        }
        updateLivePreview()
    }

    function commitEquals() {
        if (expression.length === 0) return
        const val = evaluateExpression(expression)
        if (val === null) {
            hasError = true
            displayValue = "Error"
            return
        }
        const formatted = formatNumber(val)
        if (formatted === null) {
            hasError = true
            displayValue = "Error"
            lastExpression = expression + " ="
            expression = ""
            justEvaluated = true
            return
        }
        lastExpression = expression + " ="
        displayValue = formatted
        expression = formatted
        justEvaluated = true
        hasError = false
    }

    function handleButton(action) {
        calcView.forceActiveFocus()
        if (action === "C") {
            clearAll()
        } else if (action === "BKSP") {
            backspace()
        } else if (action === "=") {
            commitEquals()
        } else {
            appendToken(action)
        }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Delete) {
            clearAll()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Backspace) {
            backspace()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Equal) {
            commitEquals()
            event.accepted = true
            return
        }
        const txt = event.text === "," ? "." : event.text
        if (txt === "c" || txt === "C") {
            clearAll()
            event.accepted = true
            return
        }
        if (/^[0-9+\-*/%.()]$/.test(txt)) {
            appendToken(txt)
            event.accepted = true
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Header + Readout Box
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 92
            radius: 8
            color: "#130b1c"
            border.width: 1
            border.color: Qt.alpha(calcView.bgAccent, 0.35)

            MouseArea {
                anchors.fill: parent
                onClicked: calcView.forceActiveFocus()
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

                    Text {
                        text: "CALCULATOR"
                        color: calcView.bgAccent
                        font.family: "monospace"
                        font.pixelSize: 10
                        font.bold: true
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        text: calcView.justEvaluated
                            ? calcView.lastExpression
                            : (calcView.expression.length > 0 ? calcView.expression : "0")
                        color: calcView.textMuted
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
                    font.pixelSize: 28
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
                    { label: "C",  action: "C",    kind: "clear" },
                    { label: "⌫",  action: "BKSP", kind: "util" },
                    { label: "%",  action: "%",    kind: "op" },
                    { label: "÷",  action: "/",    kind: "op" },

                    { label: "7",  action: "7",    kind: "num" },
                    { label: "8",  action: "8",    kind: "num" },
                    { label: "9",  action: "9",    kind: "num" },
                    { label: "×",  action: "*",    kind: "op" },

                    { label: "4",  action: "4",    kind: "num" },
                    { label: "5",  action: "5",    kind: "num" },
                    { label: "6",  action: "6",    kind: "num" },
                    { label: "−",  action: "-",    kind: "op" },

                    { label: "1",  action: "1",    kind: "num" },
                    { label: "2",  action: "2",    kind: "num" },
                    { label: "3",  action: "3",    kind: "num" },
                    { label: "+",  action: "+",    kind: "op" },

                    { label: "0",  action: "0",    kind: "num", span: 2 },
                    { label: ".",  action: ".",    kind: "num" },
                    { label: "=",  action: "=",    kind: "eq" }
                ]

                Rectangle {
                    id: btn
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.columnSpan: modelData.span ? modelData.span : 1
                    radius: 7

                    readonly property bool hovered: btnMouse.containsMouse
                    readonly property bool pressedDown: btnMouse.pressed

                    color: {
                        if (modelData.kind === "eq") {
                            return pressedDown ? Qt.darker(calcView.bgAccent, 1.2)
                                : (hovered ? Qt.lighter(calcView.bgAccent, 1.1) : calcView.bgAccent)
                        }
                        if (modelData.kind === "op" || modelData.kind === "clear") {
                            return pressedDown ? calcView.bgOperatorHover
                                : (hovered ? calcView.bgOperatorHover : calcView.bgOperator)
                        }
                        return pressedDown ? calcView.bgSurfaceHover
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
