import QtQuick
import QtQuick.Layouts
import qs as Shell
import qs.sdk

ColumnLayout {
    id: root

    property var plugin: null
    property var limit: null

    readonly property var main: plugin.main

    Layout.fillWidth: true
    spacing: plugin.s(7)

    RowLayout {
        Layout.fillWidth: true
        layoutDirection: Shell.I18n.layoutDirection
        spacing: root.plugin.s(8)

        PluginText {
            Layout.fillWidth: true
            horizontalAlignment: Shell.I18n.textAlignment
            text: root.main.limitName(root.limit)
            textFormat: Text.PlainText
            font.bold: true
            elide: Text.ElideRight
        }

        PluginText {
            text: root.main.resetText(root.limit)
            font.pixelSize: root.plugin.s(12)
            color: root.plugin.theme.subtext0
        }

        PluginText {
            Layout.minimumWidth: root.plugin.s(38)
            horizontalAlignment: Shell.I18n.rtl ? Text.AlignLeft : Text.AlignRight
            text: Math.round(root.limit.used) + "%"
            font.bold: true
            color: root.main.levelColor(root.limit.used, root.plugin.theme.text)
        }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: root.plugin.s(8)
        radius: height / 2
        color: root.plugin.theme.surface1

        Rectangle {
            x: Shell.I18n.rtl ? parent.width - width : 0
            width: root.limit.used > 0 ? Math.max(height, parent.width * root.limit.used / 100) : 0
            height: parent.height
            radius: height / 2
            color: root.main.levelColor(root.limit.used, root.plugin.theme.mauve)

            Behavior on width {
                NumberAnimation { duration: 400; easing.type: Easing.OutCubic }
            }
        }
    }
}
