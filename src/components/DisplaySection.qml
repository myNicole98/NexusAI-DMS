import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Common
import qs.Services

// Panel display target: which monitor the panel opens on. "Focused"
// follows the currently focused monitor (CompositorService); "Specific"
// pins one monitor, chosen from the list populated by `dms randr --json`.
Item {
    id: root

    property var service: null

    implicitHeight: body.implicitHeight

    // [{name, label}] from `dms randr --json` (enabled outputs only).
    property var monitors: []

    readonly property string mode: service ? service.panelScreenMode : "focused"
    readonly property string pinned: service ? service.panelScreen : ""

    function _parseRandr(text) {
        var out = [];
        try {
            var outs = JSON.parse(text).outputs || [];
            for (var i = 0; i < outs.length; i++) {
                var o = outs[i];
                if (o.enabled === false) continue;
                out.push({
                    name: String(o.name),
                    label: o.name + "  ·  " + o.width + "\u00d7" + o.height
                });
            }
        } catch (e) {
            out = [];
        }
        root.monitors = out;
    }

    // One-shot probe; re-runs each time the settings page is (re)created.
    Process {
        id: randrProc
        running: false
        command: ["dms", "randr", "--json"]
        stdout: StdioCollector {
            id: randrCollector
            waitForEnd: false
            onStreamFinished: root._parseRandr(randrCollector.text)
        }
    }

    Component.onCompleted: {
        if (!randrProc.running) randrProc.running = true;
    }

    ColumnLayout {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            SectionTitle {
                title: "Panel Display"
            }
            Item { Layout.fillWidth: true }
        }

        Text {
            Layout.fillWidth: true
            text: "Where the panel opens. Focused follows your current "
                  + "monitor; specific pins one."
            color: Theme.surfaceVariantText
            font.pixelSize: 11
            wrapMode: Text.Wrap
        }

        // ── Mode selector ──────────────────────────────────────────
        Row {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: [
                    { id: "focused", label: "Focused monitor" },
                    { id: "specific", label: "Specific monitor" }
                ]

                delegate: Rectangle {
                    id: modeChip
                    required property var modelData
                    readonly property bool active: root.mode === modelData.id
                    width: modeLabel.implicitWidth + 20
                    height: 26
                    radius: 13
                    color: modeChip.active
                        ? Theme.withAlpha(Theme.primary, 0.22)
                        : Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    Behavior on color { ColorAnimation { duration: 150 } }

                    Text {
                        id: modeLabel
                        anchors.centerIn: parent
                        text: modeChip.modelData.label
                        color: modeChip.active ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: 11
                        font.bold: modeChip.active
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!root.service) return;
                            root.service.setPanelScreenMode(modeChip.modelData.id);
                            // Switching to "specific" with nothing pinned
                            // defaults the pin to the monitor in focus, so
                            // the panel keeps opening where it already was.
                            if (modeChip.modelData.id === "specific" && !root.pinned) {
                                var f = CompositorService.getFocusedScreenName();
                                if (f) root.service.setPanelScreen(f);
                            }
                        }
                    }
                }
            }
        }

        // ── Monitor picker (specific mode only) ────────────────────
        Flow {
            Layout.fillWidth: true
            spacing: 6
            visible: root.mode === "specific"

            Repeater {
                model: root.monitors

                delegate: Rectangle {
                    id: monChip
                    required property var modelData
                    readonly property bool active: root.pinned === modelData.name
                    width: monLabel.implicitWidth + 20
                    height: 26
                    radius: 13
                    color: monChip.active
                        ? Theme.withAlpha(Theme.primary, 0.22)
                        : Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    Behavior on color { ColorAnimation { duration: 150 } }

                    Text {
                        id: monLabel
                        anchors.centerIn: parent
                        text: monChip.modelData.label
                        color: monChip.active ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: 11
                        font.bold: monChip.active
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.service)
                                root.service.setPanelScreen(monChip.modelData.name);
                        }
                    }
                }
            }

            Text {
                visible: root.monitors.length === 0
                text: "No monitors detected"
                color: Theme.surfaceVariantText
                font.pixelSize: 11
            }
        }
    }
}