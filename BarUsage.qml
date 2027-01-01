import QtQuick
import Quickshell
import qs as Shell
import qs.sdk

BarFace {
    id: root

    readonly property var main: plugin ? plugin.main : null
    readonly property var limited: main ? main.assistants.filter(assistant => main.peak(assistant) >= 0 || (assistant.problem === "" && assistant.models.length > 0)) : []
    readonly property var chips: {
        if (limited.length === 0) return isPreview ? [{ "id": "claude", "used": 42 }] : [{ "id": main && main.current ? main.current.id : "", "used": -1 }];
        const list = limited.map(assistant => ({ "id": assistant.id, "used": main.peak(assistant), "today": assistant.today }));
        return plugin.setting("show") === "closest" ? [list.reduce((most, chip) => chip.used > most.used ? chip : most)] : list;
    }

    readonly property color accent: plugin.theme.accentColor(plugin.setting("barAccent", "text"))

    onClicked: mouse => {
        const point = content.mapFromItem(root, mouse.x, mouse.y);
        const id = chips.map(chip => chip.id).find((_, index) => {
            const item = repeater.itemAt(index);
            return isVertical ? point.y < item.y + item.height + content.spacing / 2 : point.x < item.x + item.width + content.spacing / 2;
        }) || chips[chips.length - 1].id;
        const other = main && main.popupShown && main.current && main.current.id !== id;
        if (id !== "") plugin.setSetting("assistant", id);
        if (!other) root.togglePopup("usage");
    }
    onMiddleClicked: if (main) main.refresh()
    Component.onCompleted: if (!isPreview && main) main.faces++
    Component.onDestruction: {
        hoverMenu.hide();
        if (!isPreview && main) main.faces--;
    }

    Shell.HoverMenuController {
        id: hoverMenu

        function hide() {
            resetHover();
            isVisible = false;
        }
    }

    Item {
        parent: root
        anchors.fill: parent

        HoverHandler {
            enabled: !root.isPreview && root.main !== null
            onHoveredChanged: {
                if (!hovered) {
                    hoverMenu.itemExited();
                    return;
                }
                const point = root.anchorPointFor(root);
                const position = root.barWindow.barPosition;
                Shell.TrayMenuController.hide();
                Shell.PrivacyMenuController.hide();
                hoverMenu.hoveredItems++;
                hoverMenu.place(root.barWindow.screen, point.x, point.y, position === "right", position === "bottom", root.isVertical);
                hoverMenu.isVisible = !root.main.popupShown;
            }
        }
    }

    Connections {
        target: root.main

        function onPopupShownChanged() {
            hoverMenu.hide();
        }
    }

    Connections {
        target: Shell.TrayMenuController

        function onIsVisibleChanged() {
            if (Shell.TrayMenuController.isVisible) hoverMenu.hide();
        }
    }

    Connections {
        target: Shell.PrivacyMenuController

        function onIsVisibleChanged() {
            if (Shell.PrivacyMenuController.isVisible) hoverMenu.hide();
        }
    }

    Connections {
        target: root.isPreview ? null : root.barWindow

        function onBarPositionChanged() {
            hoverMenu.hide();
        }

        function onIsRevealedChanged() {
            if (!root.barWindow.isRevealed) hoverMenu.hide();
        }
    }

    LazyLoader {
        active: !root.isPreview && root.main !== null && root.barWindow !== null

        UsagePopout {
            plugin: root.plugin
            controller: hoverMenu
            bar: root.barWindow
            onClicked: root.togglePopup("usage")
        }
    }

    Grid {
        id: content

        columns: root.isVertical ? 1 : root.chips.length
        spacing: root.s(12)
        horizontalItemAlignment: Grid.AlignHCenter
        verticalItemAlignment: Grid.AlignVCenter

        Repeater {
            id: repeater

            model: root.chips

            Grid {
                id: chip

                required property var modelData
                readonly property color tint: root.main ? root.main.levelColor(modelData.used, root.accent) : root.accent

                columns: root.isVertical ? 1 : 2
                spacing: root.s(5)
                horizontalItemAlignment: Grid.AlignHCenter
                verticalItemAlignment: Grid.AlignVCenter

                PluginIcon {
                    visible: chip.modelData.id === ""
                    text: "󰚩"
                    font.pixelSize: root.s(15)
                    color: plugin.theme.overlay1
                }

                AssistantIcon {
                    visible: chip.modelData.id !== ""
                    plugin: root.plugin
                    assistant: chip.modelData.id
                    size: root.s(14)
                }

                PluginText {
                    visible: (chip.modelData.used >= 0 || chip.modelData.today !== undefined) && plugin.setting("showPercent")
                    text: chip.modelData.used >= 0 ? Math.round(chip.modelData.used) + (root.isVertical ? "" : "%") : root.main.compact(chip.modelData.today)
                    font.pixelSize: root.s(root.isVertical ? 11 : 13)
                    font.bold: true
                    color: chip.tint
                }
            }
        }
    }
}
