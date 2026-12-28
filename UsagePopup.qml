import QtQuick
import QtQuick.Layouts
import qs as Shell
import qs.sdk

Popup {
    id: root

    readonly property var main: plugin ? plugin.main : null
    readonly property var assistant: main ? main.current : null
    readonly property var day: assistant && chart.hovered >= 0 ? assistant.days[chart.hovered] : null
    readonly property var counts: {
        if (!assistant) return { "input": 0, "output": 0, "cached": 0 };
        if (day) return day;
        return assistant.days.reduce((sum, one) => ({ "input": sum.input + one.input, "output": sum.output + one.output, "cached": sum.cached + one.cached }), { "input": 0, "output": 0, "cached": 0 });
    }
    readonly property string problem: assistant ? main.problemText(assistant) : ""

    property real introMain: 0
    property real introContent: 0
    property var exitCallback: null

    function startExit(done) {
        exitCallback = done;
        introAnim.stop();
        exitAnim.restart();
    }

    function finishExit() {
        exitCallback();
        if (visible) introAnim.restart();
    }

    onVisibleChanged: {
        introAnim.stop();
        exitAnim.stop();
        introMain = 0;
        introContent = 0;
        if (visible) introAnim.restart();
    }

    Binding {
        target: root.main
        property: "popupShown"
        value: root.shown
        when: root.main !== null
    }

    ParallelAnimation {
        id: introAnim

        NumberAnimation { target: root; property: "introMain"; to: 1; duration: 800; easing.type: Easing.OutExpo }
        SequentialAnimation {
            PauseAnimation { duration: 100 }
            NumberAnimation { target: root; property: "introContent"; to: 1; duration: 700; easing.type: Easing.OutExpo }
        }
    }

    SequentialAnimation {
        id: exitAnim

        ParallelAnimation {
            NumberAnimation { target: root; property: "introContent"; to: 0; duration: 150; easing.type: Easing.InCubic }
            SequentialAnimation {
                PauseAnimation { duration: 50 }
                NumberAnimation { target: root; property: "introMain"; to: 0; duration: 150; easing.type: Easing.InQuart }
            }
        }
        ScriptAction { script: root.finishExit() }
    }

    component Rise: Translate {
        y: root.plugin.s(15) * (1 - root.introContent)
    }

    component Count: ColumnLayout {
        property string label: ""
        property real value: 0

        spacing: root.plugin.s(2)

        PluginText {
            Layout.fillWidth: true
            horizontalAlignment: Shell.I18n.textAlignment
            text: root.main.compact(value)
            font.bold: true
        }

        PluginText {
            Layout.fillWidth: true
            horizontalAlignment: Shell.I18n.textAlignment
            text: label
            font.pixelSize: root.plugin.s(11)
            color: root.plugin.theme.subtext0
            elide: Text.ElideRight
        }
    }

    PluginCard {
        anchors.fill: parent
        baseColor: root.plugin.theme.base
        opacity: root.introMain
        scale: 0.95 + 0.05 * root.introMain
        transform: Translate { y: root.plugin.s(20) * (1 - root.introMain) }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: plugin.s(20)
            visible: root.assistant !== null
            spacing: plugin.s(16)

            RowLayout {
                Layout.fillWidth: true
                layoutDirection: Shell.I18n.layoutDirection
                spacing: plugin.s(8)

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: plugin.s(2)

                    PluginText {
                        Layout.fillWidth: true
                        horizontalAlignment: Shell.I18n.textAlignment
                        text: root.assistant ? root.assistant.name : ""
                        font.pixelSize: plugin.s(22)
                        font.weight: Font.Black
                        elide: Text.ElideRight
                    }

                    PluginText {
                        Layout.fillWidth: true
                        horizontalAlignment: Shell.I18n.textAlignment
                        text: root.assistant ? root.main.summary(root.assistant) : ""
                        textFormat: Text.PlainText
                        color: plugin.theme.subtext0
                        elide: Text.ElideRight
                    }
                }

                Repeater {
                    model: root.main && root.main.assistants.length > 1 ? root.main.assistants.map(assistant => assistant.id) : []

                    PluginIconButton {
                        id: tab

                        required property string modelData
                        readonly property bool picked: root.assistant !== null && modelData === root.assistant.id

                        size: root.plugin.s(38)
                        accentColor: picked ? root.plugin.theme.surface2 : root.plugin.theme.surface0
                        onClicked: root.plugin.setSetting("assistant", modelData)

                        AssistantIcon {
                            anchors.centerIn: parent
                            plugin: root.plugin
                            assistant: tab.modelData
                            size: root.plugin.s(18)
                        }
                    }
                }
            }

            PluginCard {
                Layout.fillWidth: true
                implicitHeight: limits.implicitHeight + plugin.s(32)
                opacity: root.introContent
                transform: Rise {}

                ColumnLayout {
                    id: limits

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: plugin.s(16)
                    spacing: plugin.s(14)

                    Repeater {
                        model: root.assistant ? root.assistant.limits.slice(0, 4) : []

                        LimitRow {
                            required property var modelData

                            plugin: root.plugin
                            limit: modelData
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.assistant !== null && root.main.paid(root.assistant)
                        layoutDirection: Shell.I18n.layoutDirection
                        spacing: plugin.s(8)

                        PluginText {
                            Layout.fillWidth: true
                            horizontalAlignment: Shell.I18n.textAlignment
                            text: plugin.t("spent", "Spent in 7 days")
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        PluginText {
                            text: root.assistant ? root.main.money(root.assistant.spent) : ""
                            font.bold: true
                        }
                    }

                    PluginText {
                        Layout.fillWidth: true
                        visible: text !== ""
                        horizontalAlignment: Shell.I18n.textAlignment
                        text: root.problem
                        font.pixelSize: plugin.s(12)
                        color: plugin.theme.subtext0
                        wrapMode: Text.Wrap
                    }
                }
            }

            PluginCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                opacity: root.introContent
                transform: Rise {}

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: plugin.s(16)
                    spacing: plugin.s(14)

                    RowLayout {
                        Layout.fillWidth: true
                        layoutDirection: Shell.I18n.layoutDirection

                        PluginText {
                            Layout.fillWidth: true
                            horizontalAlignment: Shell.I18n.textAlignment
                            text: root.day ? new Date(root.day.date + "T12:00").toLocaleDateString(Qt.locale(Shell.I18n.qtLocaleName), "dddd, d MMMM") : plugin.t("last_days", "Last 7 days")
                            font.bold: true
                            elide: Text.ElideRight
                        }

                        PluginText {
                            text: plugin.t("tokens", "{n} tokens").replace("{n}", root.main ? root.main.compact(root.main.total(root.counts)) : "")
                            font.bold: true
                        }
                    }

                    TokenChart {
                        id: chart

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: plugin.s(40)
                        plugin: root.plugin
                        days: root.assistant ? root.assistant.days : []
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        layoutDirection: Shell.I18n.layoutDirection
                        uniformCellSizes: true
                        spacing: plugin.s(8)

                        Count {
                            Layout.fillWidth: true
                            label: plugin.t("input", "Input")
                            value: root.counts.input
                        }

                        Count {
                            Layout.fillWidth: true
                            label: plugin.t("output", "Output")
                            value: root.counts.output
                        }

                        Count {
                            Layout.fillWidth: true
                            label: plugin.t("cached", "From cache")
                            value: root.counts.cached
                        }
                    }
                }
            }

            PluginCard {
                Layout.fillWidth: true
                visible: root.assistant !== null && root.assistant.models.length > 0
                implicitHeight: models.implicitHeight + plugin.s(32)
                opacity: root.introContent
                transform: Rise {}

                ColumnLayout {
                    id: models

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: plugin.s(16)
                    spacing: plugin.s(8)

                    Repeater {
                        model: root.assistant ? root.assistant.models.slice(0, 4) : []

                        RowLayout {
                            required property var modelData

                            Layout.fillWidth: true
                            layoutDirection: Shell.I18n.layoutDirection
                            spacing: plugin.s(8)

                            PluginText {
                                Layout.fillWidth: true
                                horizontalAlignment: Shell.I18n.textAlignment
                                text: root.main.modelName(modelData.id)
                                textFormat: Text.PlainText
                                color: plugin.theme.subtext0
                                elide: Text.ElideRight
                            }

                            PluginText {
                                text: root.main.compact(modelData.tokens)
                                font.bold: true
                            }
                        }
                    }
                }
            }
        }

        ColumnLayout {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: plugin.s(32)
            visible: root.assistant === null
            spacing: plugin.s(8)

            PluginIcon {
                Layout.alignment: Qt.AlignHCenter
                text: "󰚩"
                font.pixelSize: plugin.s(32)
                color: plugin.theme.overlay1
            }

            PluginText {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: root.main ? root.main.notice.title : ""
                font.pixelSize: plugin.s(14)
                font.bold: true
                wrapMode: Text.Wrap
            }

            PluginText {
                Layout.fillWidth: true
                visible: text !== ""
                horizontalAlignment: Text.AlignHCenter
                text: root.main ? root.main.notice.text : ""
                font.pixelSize: plugin.s(12)
                color: plugin.theme.subtext0
                wrapMode: Text.Wrap
            }
        }
    }
}
