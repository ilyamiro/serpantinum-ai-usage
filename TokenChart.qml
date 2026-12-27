import QtQuick
import QtQuick.Layouts
import qs as Shell
import qs.sdk

Item {
    id: root

    property var plugin: null
    property var days: []
    property int hovered: -1

    readonly property real most: days.reduce((most, day) => Math.max(most, plugin.main.total(day)), 1)

    RowLayout {
        anchors.fill: parent
        layoutDirection: Shell.I18n.layoutDirection
        uniformCellSizes: true
        spacing: root.plugin.s(8)

        Repeater {
            model: root.days.length

            Item {
                id: column

                required property int index
                readonly property var day: root.days[index] || { "date": "", "input": 0, "output": 0, "cached": 0 }

                Layout.fillWidth: true
                Layout.fillHeight: true

                HoverHandler {
                    onHoveredChanged: {
                        if (hovered) root.hovered = column.index;
                        else if (root.hovered === column.index) root.hovered = -1;
                    }
                }

                Item {
                    id: area

                    anchors.top: parent.top
                    anchors.bottom: weekday.top
                    anchors.bottomMargin: root.plugin.s(6)
                    width: parent.width

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: Math.max(root.plugin.s(4), parent.height * root.plugin.main.total(column.day) / root.most)
                        radius: Math.min(root.plugin.theme.borderRadius, width / 2, height / 2)
                        color: root.hovered === column.index || (root.hovered < 0 && root.plugin.main.total(column.day) > 0) ? root.plugin.theme.mauve : root.plugin.theme.surface2

                        Behavior on color {
                            ColorAnimation { duration: 150 }
                        }
                    }
                }

                PluginText {
                    id: weekday

                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.locale(Shell.I18n.qtLocaleName).dayName(new Date(column.day.date + "T12:00").getDay(), Locale.ShortFormat)
                    font.pixelSize: root.plugin.s(11)
                    font.bold: column.index === root.days.length - 1
                    color: font.bold ? root.plugin.theme.text : root.plugin.theme.subtext0
                }
            }
        }
    }
}
