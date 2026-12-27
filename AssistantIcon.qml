import QtQuick
import QtQuick.Effects

Item {
    id: root

    property var plugin: null
    property string assistant: ""
    property real size: 16
    property color color: plugin.theme.text

    implicitWidth: size
    implicitHeight: size

    Image {
        anchors.fill: parent
        source: root.assistant !== "" ? root.plugin.dir + "icons/" + root.assistant + ".svg" : ""
        sourceSize: Qt.size(Math.ceil(root.size * 2), Math.ceil(root.size * 2))
        fillMode: Image.PreserveAspectFit
        layer.enabled: true
        layer.effect: MultiEffect {
            colorization: 1
            colorizationColor: root.color
        }
    }
}
