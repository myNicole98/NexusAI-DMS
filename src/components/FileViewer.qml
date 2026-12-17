import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import qs.Widgets
import "../lib/SyntaxHighlight.js" as SyntaxHighlight

// In-panel code viewer for the file chips: a dim scrim with a centered
// inset card (~85% of the panel) — the settings surface's presentation
// family, but floating with margins so it reads as a popup. Display-only:
// saving rides the same pendingSave picker flow as the chip's save icon.
// Closes via ✕, scrim click, or Esc.
Item {
    id: viewer

    property var service: null
    // {name, code, lang} while open; null when closed.
    property var request: null
    signal closeRequested()

    readonly property bool shown: request !== null

    anchors.fill: parent
    // historyScrim lesson: a full-size overlay left visible at opacity 0
    // blocks every cursor update underneath. `shown` keeps the item
    // focusable from the FIRST frame of the fade-in (an invisible item
    // cannot take focus), and the opacity tail keeps `visible` true
    // until the fade lands.
    visible: shown || opacity > 0.01
    opacity: shown ? 1 : 0
    Behavior on opacity {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    function open(req) {
        request = req;
        // Focus after the item is mapped, or forceActiveFocus is a no-op.
        Qt.callLater(function () { card.forceActiveFocus(); });
    }

    function close() {
        request = null;
        // The chat root takes focus back (settings' onStateChanged
        // pattern) so the composer works again.
        if (viewer.parent) viewer.parent.forceActiveFocus();
    }

    // Same Theme mapping as MessageBubble's mdColors.syntax.
    readonly property var syntaxPalette: ({
        comment: Theme.surfaceVariantText,
        string: Theme.success,
        number: Theme.warning,
        keyword: Theme.secondary,
        "function": Theme.info,
        type: Theme.tertiary
    })

    Rectangle {
        id: scrim
        anchors.fill: parent
        radius: Theme.cornerRadius
        color: Theme.withAlpha(Theme.surfaceContainerLowest, 0.55)
        MouseArea {
            anchors.fill: parent
            enabled: viewer.shown
            onClicked: viewer.closeRequested()
        }
    }

    Rectangle {
        id: card
        width: parent.width * 0.85
        height: parent.height * 0.85
        anchors.centerIn: parent
        radius: Theme.cornerRadius
        color: Theme.surfaceContainer
        border.width: 1
        border.color: Theme.withAlpha(Theme.outlineVariant, 0.7)
        focus: true
        Keys.onEscapePressed: event => {
            viewer.closeRequested();
            event.accepted = true;
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                DIcon {
                    name: "description"
                    size: 18
                    color: Theme.primary
                }
                Text {
                    Layout.fillWidth: true
                    text: viewer.request ? viewer.request.name : ""
                    color: Theme.surfaceText
                    font.pixelSize: 14
                    font.bold: true
                    elide: Text.ElideMiddle
                }
                ActionIcon {
                    iconName: "content_copy"
                    onClicked: Quickshell.execDetached(
                        ["dms", "cl", "copy",
                         viewer.request ? viewer.request.code : ""])
                }
                ActionIcon {
                    iconName: "save"
                    visible: viewer.request && viewer.request.code
                        && viewer.request.code.length > 0
                    onClicked: if (viewer.service)
                        viewer.service.requestFileSave(viewer.request)
                }
                ActionIcon {
                    iconName: "close"
                    onClicked: viewer.closeRequested()
                }
            }

            // The bubble's code-block renderer: readOnly RichText with
            // a <pre> wrap. The TextArea renders at full content height
            // and THIS Flickable owns the scrolling — the codebase's
            // proven pattern (MessageBubble's tool detail, NexusChat's
            // log). The bare TextArea's own scroll did not engage for
            // long files; the DScrollbar makes the overflow visible.
            Flickable {
                id: codeFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: codeBody.implicitHeight
                ScrollBar.vertical: DScrollbar {}

                TextArea {
                    id: codeBody
                    x: 0
                    y: 0
                    width: codeFlick.width
                    readOnly: true
                    textFormat: TextEdit.RichText
                    wrapMode: TextEdit.Wrap
                    text: viewer.request
                        ? "<pre style=\"white-space: pre-wrap; margin: 0;\">"
                          + SyntaxHighlight.highlightCode(viewer.request.code,
                              viewer.request.lang, viewer.syntaxPalette)
                          + "</pre>"
                        : ""
                    color: Theme.surfaceText
                    font.family: "monospace"
                    font.pixelSize: 12
                    background: null
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                }
            }
        }
    }

    // MessageBubble's HoverIcon is file-local; this is the same pattern
    // trimmed to the viewer's header actions.
    component ActionIcon: Rectangle {
        id: act
        color: "transparent"
        property string iconName: ""
        property int iconSize: 18
        signal clicked()
        property bool _hovered: false
        HoverHandler {
            id: actHover
            cursorShape: Qt.PointingHandCursor
            onHoveredChanged: parent._hovered = hovered
        }
        TapHandler { onTapped: act.clicked() }
        DIcon {
            anchors.centerIn: parent
            name: act.iconName
            size: act.iconSize
            color: act._hovered ? Theme.primary : Theme.surfaceVariantText
            Behavior on color { ColorAnimation { duration: 180 } }
        }
        implicitWidth: 18
        implicitHeight: 18
    }
}
