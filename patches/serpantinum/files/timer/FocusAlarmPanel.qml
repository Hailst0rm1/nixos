// Alarm tab of the timer: rings at a time of day. State lives in FocusTimer
// beside the countdown, stopwatch and pomodoro, so the bar pill, the finish
// modal (TimerAlert) and `serpantinum timer alarmToggle` all see it.
import QtQuick
import QtQuick.Layouts
import "../../"
import "../../../"

FocusPanel {
    id: root

    property string iconFont: ThemeBackend.iconFont
    readonly property bool isArmed: FocusTimer.isAlarmArmed

    function toggle() {
        FocusTimer.toggleAlarm();
    }

    Shortcut { enabled: root.visible && root.isActiveTab && !alarmSelector.isEditing; sequence: "Return"; onActivated: root.toggle() }
    Shortcut { enabled: root.visible && root.isActiveTab && !alarmSelector.isEditing; sequence: "Enter"; onActivated: root.toggle() }

    Item {
        anchors.fill: parent
        anchors.margins: root.padding

        Item {
            anchors.top: parent.top
            anchors.bottom: controls.top
            anchors.left: parent.left
            anchors.right: parent.right

            ColumnLayout {
                anchors.centerIn: parent
                spacing: root.s(6)
                visible: root.isArmed

                FocusTimeCard {
                    Layout.alignment: Qt.AlignHCenter
                    padX: root.s(26)
                    padY: root.s(10)

                    Text {
                        text: FocusTimer.formatTime(FocusTimer.alarmRemainingMs, false)
                        font.family: ThemeBackend.fontFamily
                        font.weight: Font.Black
                        font.pixelSize: root.s(58)
                        color: ThemeBackend.text
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: I18n.t("quickactions.timer.alarm.rings_at", { time: FocusTimer.formatTimeOfDay(FocusTimer.alarmTimeOfDayMs) })
                    font.family: ThemeBackend.fontFamily
                    font.bold: true
                    font.pixelSize: root.s(14)
                    color: ThemeBackend.subtext0
                }
            }

            TimeSelector {
                id: alarmSelector
                anchors.centerIn: parent
                visible: !root.isArmed
                showSeconds: false
                wrapSegments: true
                valueMs: FocusTimer.alarmTimeOfDayMs
                isActive: root.visible && root.isActiveTab && !root.isArmed
                isWidgetVisible: root.widgetVisible
                iconFont: root.iconFont
                baseColor: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
                accentColor: ThemeBackend.mauve
                textColor: ThemeBackend.text
                subTextColor: ThemeBackend.subtext0
                borderColor: root.alpha(ThemeBackend.surface1, 0.5)
                activeTextColor: ThemeBackend.mantle
                scaleMultiplier: 1.4
                onValueChanged: function(newMs) { FocusTimer.setAlarmTime(newMs); }
            }
        }

        // One button: the alarm is armed or it is not. A reset that dropped
        // the set time would be the only destructive control here.
        Item {
            id: controls
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.s(10)
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.s(64)

            IconButton {
                size: root.s(64)
                cornerRadius: ThemeBackend.borderRadius
                buttonIcon: root.isArmed ? "" : ""
                iconFontSize: root.s(24)
                accentColor: ThemeBackend.mauve
                bgOpacity: ThemeBackend.elementOpacity
                textColor: ThemeBackend.mantle
                anchors.centerIn: parent
                onClicked: root.toggle()
            }
        }
    }
}
