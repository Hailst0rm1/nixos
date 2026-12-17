// Standalone timer window: upstream's quick-actions Timer tab (countdown,
// stopwatch, pomodoro, plus our alarm) in a popup of its own, so it opens
// on a key with the sidebar switched off. Registered as "timer" in
// WindowRegistry.js: `serpantinum msg toggle timer`.
import QtQuick
import QtQuick.Window
import "../"
import "../quickactions/actions" as Actions

Item {
    id: window
    focus: true

    // Tab / Shift+Tab step through timer, stopwatch, pomodoro and alarm,
    // wrapping at both ends. Off while a time field is being typed into, so
    // the key stays with the field.
    readonly property bool typing: Window.activeFocusItem !== null
        && Window.activeFocusItem.cursorPosition !== undefined
    function cycleTab(delta) {
        let next = (timer.tabMode + delta + 4) % 4;
        timer.tabTouched = true;
        timer.tabMode = next;
        // FocusTimer's modes stop at pomodoro; the alarm runs beside them.
        if (next < 3) FocusTimer.setActiveMode(next);
    }
    Shortcut { enabled: window.visible && !window.typing; sequence: "Tab"; onActivated: window.cycleTab(1) }
    // Shift+Tab arrives as Backtab on some stacks; bind both.
    Shortcut { enabled: window.visible && !window.typing; sequence: "Shift+Tab"; onActivated: window.cycleTab(-1) }
    Shortcut { enabled: window.visible && !window.typing; sequence: "Backtab"; onActivated: window.cycleTab(-1) }

    // Same surface every other centred popup uses (NetworkPopup, SysMonPanel).
    Rectangle {
        anchors.fill: parent
        radius: ThemeBackend.borderRadius
        color: ThemeBackend.base
        border.width: 1
        border.color: ThemeBackend.surface0
        clip: true

        Actions.Timer {
            id: timer
            anchors.fill: parent
            anchors.margins: Scaler.s(8)
        }
    }
}
