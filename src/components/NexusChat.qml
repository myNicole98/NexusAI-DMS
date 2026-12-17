import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import qs.Modals.FileBrowser
import qs.Widgets

Item {
    id: chat

    property var service: null
    property var panel: null

    // History drawer visibility; the panel-bar menu button toggles it.
    property bool historyOpen: false

    state: "chat"
    states: [
        State { name: "chat" },
        State { name: "settings" }
    ]

    // Save on leave; collapse the settings sections back to defaults.
    onStateChanged: {
        if (state !== "settings") {
            chat.forceActiveFocus();
            settingsView.resetSections();
        }
    }

    // A permission request is time-sensitive (60 s window): never let it
    // sit behind the settings overlay. Bring the chat forward instead.
    Connections {
        target: chat.service
        function onPendingApprovalChanged() {
            if (chat.service && chat.service.pendingApproval
                && chat.state === "settings")
                chat.state = "chat";
        }
    }

    // Called by NexusPanel when the panel finishes sliding in.
    function focusInput() {
        if (state === "chat" && composer.focusInput)
            composer.focusInput();
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Chat box: follows panel opacity, slightly darker for readability.
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.cornerRadius
            color: Theme.withAlpha(Qt.darker(Theme.surfaceContainer, 1.15),
                                   Theme.popupTransparency)
            clip: true

            MessageList {
                id: messageList
                anchors.fill: parent
                anchors.margins: 6
                service: chat.service
            }

            // Centered plugin logo for the empty conversation.
            HexSphereLogo {
                anchors.centerIn: parent
                radius: 66
                // Same opacity-driven visible pattern as the chip
                // below: the empty-state fade-out must get to play.
                opacity: (chat.service ? chat.service.messageCount === 0 : true) ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 250 } }
            }

            // Status chips, bottom-left of the chat box just above the
            // composer gap: MCP toolset count, the native web tools
            // indicator, and bash access. All three only show on an empty
            // conversation (they fade away once the chat starts). A Flow,
            // not a Row: three chips are wider than a narrow panel and
            // must wrap to a second line instead of running off the edge
            // (the surface clips, so overflow reads as a cut-off chip).
            Flow {
                id: statusChips
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.bottomMargin: 8
                spacing: 8
                flow: Flow.LeftToRight

                // Active-toolset chip: counts MCP servers currently
                // contributing tools; only shows when that's > 0.
                Rectangle {
                    id: toolsetChip
                    readonly property int count: chat.service
                        ? chat.service.activeToolsetCount() : 0
                    // Freezes at the last non-zero count so the label
                    // doesn't flip to "0 Active Toolsets" mid fade-out.
                    readonly property int displayCount: count > 0 ? count : lastNonZero
                    property int lastNonZero: 0
                    onCountChanged: if (count > 0) lastNonZero = count
                    readonly property bool chatEmpty: chat.service
                        ? chat.service.messageCount === 0 : true
                    readonly property bool shown: count > 0 && chatEmpty
                    width: chipRow.implicitWidth + 20
                    height: 28
                    radius: 8
                    // visible derives from opacity (never from `shown`):
                    // flipping visible directly would hide the item before
                    // the fade-out animation could play.
                    opacity: shown ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 220 } }
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.75)
                    border.width: 1
                    border.color: Theme.withAlpha(Theme.outlineVariant, 0.7)

                    Row {
                        id: chipRow
                        anchors.centerIn: parent
                        spacing: 6

                        DIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "construction"
                            size: 14
                            color: Theme.primary
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: toolsetChip.displayCount === 1
                                ? "1 Active Toolset"
                                : toolsetChip.displayCount + " Active Toolsets"
                            color: Theme.surfaceVariantText
                            font.pixelSize: 12
                        }
                    }
                }

                // Web search chip: independent of the MCP count — shows
                // while the native tools master switch is on (and at
                // least one native tool is enabled — screen capture
                // counts: it must never be live with no UI indicator).
                Rectangle {
                    id: webSearchChip
                    readonly property bool nativeOn: chat.service
                        ? chat.service.webToolsEnabled
                          && (chat.service.webSearchEnabled
                              || chat.service.webFetchEnabled
                              || chat.service.screenshotEnabled)
                        : false
                    readonly property bool chatEmpty: chat.service
                        ? chat.service.messageCount === 0 : true
                    // Hermes runs its own server-side tools — the pill
                    // would claim capabilities the wire body no longer
                    // carries (design §3b).
                    readonly property bool hermesActive: chat.service
                        ? chat.service.activeFormat === "hermes" : false
                    readonly property bool shown: nativeOn && chatEmpty && !hermesActive
                    width: webChipRow.implicitWidth + 20
                    height: 28
                    radius: 8
                    opacity: shown ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 220 } }
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.75)
                    border.width: 1
                    border.color: Theme.withAlpha(Theme.outlineVariant, 0.7)

                    Row {
                        id: webChipRow
                        anchors.centerIn: parent
                        spacing: 6

                        DIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "home_repair_service"
                            size: 14
                            color: Theme.primary
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Native Tools Enabled"
                            color: Theme.surfaceVariantText
                            font.pixelSize: 12
                        }
                    }
                }

                // Shell chip: bash access is its own master switch, so it
                // gets its own pill — without one a live bash toolset reads
                // as "nothing enabled".
                Rectangle {
                    id: shellStatusChip
                    readonly property bool on: chat.service
                        ? chat.service.shellEnabled : false
                    // Deliberately the YOLO flag alone, not `on && yolo`:
                    // switching bash off would otherwise rewrite this label
                    // and tint mid fade-out ("Bash Access — YOLO" flipped to
                    // "Bash Access Enabled"). Visibility already keys on
                    // `on` via `shown`, so an armed-but-off state can never
                    // show the chip — only its outgoing frames keep their
                    // appearance. (The composer's terminal icon keeps the
                    // `on && yolo` tint: it stays put when bash goes off.)
                    readonly property bool yolo: chat.service
                        ? chat.service.shellYoloEnabled : false
                    readonly property bool chatEmpty: chat.service
                        ? chat.service.messageCount === 0 : true
                    readonly property bool hermesActive: chat.service
                        ? chat.service.activeFormat === "hermes" : false
                    readonly property bool shown: on && chatEmpty && !hermesActive
                    width: shellStatusRow.implicitWidth + 20
                    height: 28
                    radius: 8
                    opacity: shown ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 220 } }
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.75)
                    border.width: 1
                    border.color: Theme.withAlpha(
                        shellStatusChip.yolo
                            ? Theme.error : Theme.outlineVariant, 0.7)
                    Behavior on border.color { ColorAnimation { duration: 220 } }

                    Row {
                        id: shellStatusRow
                        anchors.centerIn: parent
                        spacing: 6

                        DIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "terminal"
                            size: 14
                            color: shellStatusChip.yolo
                                ? Theme.error : Theme.primary
                            Behavior on color { ColorAnimation { duration: 220 } }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: shellStatusChip.yolo
                                ? "Bash Access — YOLO" : "Bash Access Enabled"
                            color: Theme.surfaceVariantText
                            font.pixelSize: 12
                        }
                    }
                }
            }

            // History drawer
            Rectangle {
                id: historyScrim
                anchors.fill: parent
                radius: Theme.cornerRadius
                visible: chat.service && chat.service.historyEnabled
                         && opacity > 0.01
                opacity: chat.historyOpen ? 1 : 0
                color: Theme.withAlpha(Theme.surfaceContainerLowest, 0.55)
                Behavior on opacity { NumberAnimation { duration: 200 } }
                MouseArea {
                    anchors.fill: parent
                    enabled: chat.historyOpen
                    onClicked: chat.historyOpen = false
                }
            }

            Rectangle {
                id: historyDrawer
                visible: chat.service && chat.service.historyEnabled
                         && (chat.historyOpen
                             || historyDrawer.x > -historyDrawer.width)
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Math.min(314, parent.width * 0.78)
                radius: Theme.cornerRadius
                color: Theme.surfaceContainer
                border.width: 1
                border.color: Theme.withAlpha(Theme.outlineVariant, 0.7)
                x: chat.historyOpen ? 0 : -width - 12
                Behavior on x {
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }

                Column {
                    id: drawerCol
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 8

                    Text {
                        text: "Chats"
                        color: Theme.surfaceText
                        font.pixelSize: 14
                        font.bold: true
                        leftPadding: 4
                    }

                    Rectangle {
                        id: newChatRow
                        width: parent.width
                        height: 40
                        radius: 8
                        color: newChatHover.hovered
                            ? Theme.withAlpha(Theme.primary, 0.14)
                            : Theme.withAlpha(Theme.surfaceContainerHigh, 0.4)
                        Behavior on color { ColorAnimation { duration: 150 } }

                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            DIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "add"
                                size: 18
                                color: Theme.primary
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "New chat"
                                color: Theme.surfaceText
                                font.pixelSize: 13
                            }
                        }

                        HoverHandler {
                            id: newChatHover
                            cursorShape: Qt.PointingHandCursor
                        }

                        TapHandler {
                            onTapped: {
                                chat.historyOpen = false;
                                if (chat.service) chat.service.newChat();
                            }
                        }
                    }

                    Flickable {
                        id: chatListScroll
                        width: parent.width
                        height: parent.height - drawerCol.spacing * 2
                                - 20 /* header */ - newChatRow.height
                        contentWidth: width
                        contentHeight: chatListCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: chatListCol
                            width: chatListScroll.width
                            spacing: 4

                            Repeater {
                                model: chat.service ? chat.service.chats : []

                                delegate: Rectangle {
                                    id: chatRow
                                    required property var modelData
                                    readonly property bool isActive:
                                        chat.service && modelData
                                        && modelData.id === chat.service.activeChatId
                                    width: parent.width
                                    height: 40
                                    radius: 8
                                    color: isActive
                                        ? Theme.withAlpha(Theme.primary, 0.18)
                                        : (rowHover.hovered
                                           ? Theme.withAlpha(Theme.surfaceContainerHigh, 0.7)
                                           : "transparent")
                                    Behavior on color { ColorAnimation { duration: 150 } }

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.right: rowDelete.left
                                        anchors.rightMargin: 4
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: (chat.service && chatRow.modelData)
                                            ? chat.service.chatDisplayTitle(chatRow.modelData)
                                            : ""
                                        color: chatRow.isActive
                                            ? Theme.primary : Theme.surfaceText
                                        font.pixelSize: 13
                                        elide: Text.ElideRight
                                    }

                                    DActionButton {
                                        id: rowDelete
                                        anchors.right: parent.right
                                        anchors.rightMargin: 4
                                        anchors.verticalCenter: parent.verticalCenter
                                        iconName: "delete"
                                        iconSize: 16
                                        iconColor: Theme.surfaceVariantText
                                        opacity: rowHover.hovered ? 1 : 0
                                        Behavior on opacity {
                                            NumberAnimation { duration: 150 }
                                        }
                                        onClicked: if (chat.service)
                                            chat.service.deleteChat(chatRow.modelData.id)
                                    }

                                    HoverHandler {
                                        id: rowHover
                                        cursorShape: Qt.PointingHandCursor
                                    }

                                    TapHandler {
                                        onTapped: {
                                            if (!chatRow.modelData) return;
                                            chat.historyOpen = false;
                                            if (chat.service)
                                                chat.service.openChat(chatRow.modelData.id);
                                        }
                                    }
                                }
                            }

                            Text {
                                visible: !chat.service
                                         || chat.service.chats.length === 0
                                text: "No saved chats yet"
                                color: Theme.surfaceVariantText
                                font.pixelSize: 12
                                anchors.horizontalCenter: parent.horizontalCenter
                                topPadding: 12
                            }
                        }

                        ScrollBar.vertical: DScrollbar {}
                    }
                }
            }
        }

        // Shell permission card: in the layout flow directly above the
        // composer — it never covers the conversation, and needs no
        // z-order fight with the settings overlay. Zero height when idle.
        ShellApprovalCard {
            id: shellApprovalCard
            Layout.fillWidth: true
            service: chat.service
        }

        // Inline-save result: one line, same slot, self-clearing on the
        // service's timer. It reports the path the user chose, so it is
        // worth reading once; nothing else needs to persist it.
        RowLayout {
            id: saveHintRow
            Layout.fillWidth: true
            visible: chat.service ? chat.service.saveHint.length > 0 : false
            spacing: 7

            readonly property bool failed: chat.service
                ? chat.service.saveHint.indexOf("Couldn't") === 0 : false

            DIcon {
                name: saveHintRow.failed ? "error" : "check"
                size: 14
                color: saveHintRow.failed ? Theme.error : Theme.primary
            }

            Text {
                Layout.fillWidth: true
                text: chat.service ? chat.service.saveHint : ""
                color: saveHintRow.failed
                    ? Theme.error : Theme.surfaceVariantText
                font.pixelSize: 12
                elide: Text.ElideMiddle
            }
        }

        // The save picker and its driver live at the root of this file,
        // outside the layout: a LazyLoader inside a ColumnLayout would add
        // spacing even while idle.

        ChatComposer {
            id: composer
            Layout.fillWidth: true
            service: chat.service
            placeholder: chat.service ? chat.service.placeholder : "Ask anything…"
            onSubmitted: (text, images) => {
                // While a user message is being edited the composer
                // submit performs the edit (drops everything after
                // that message, regenerates); otherwise a normal send.
                if (chat.service && chat.service.editingMessageId.length > 0)
                    chat.service.editUserMessage(chat.service.editingMessageId, text);
                else
                    chat.service.sendMessage(text, images);
            }
            onEscapePressed: {
                if (chat.state === "settings")
                    chat.state = "chat";
                else if (chat.service && chat.service.editingMessageId.length > 0)
                    chat.service.cancelEditUserMessage();
                else if (chat.panel)
                    chat.panel.hide();
            }
            onNewChatRequested: {
                if (chat.service) {
                    chat.service.newChat();
                    chat.state = "chat";
                }
            }

            Connections {
                target: chat.service
                // Edit requested from a message bubble: the composer
                // receives the message text and takes focus.
                function onEditRequested(text) {
                    composer.setText(text);
                    composer.focusInput();
                }
            }
        }

        // Bottom bar: provider chip, model chip, MCP toggle, then
        // optional-params popup bottom-left; context meter pinned to
        // the far right as an overlay. The RowLayout is anchored
        // inside a wrapper so the meter never participates in the
        // row's minimum width — in a narrow panel the row may
        // overflow (pre-existing), but the meter stays visible at
        // the right edge.
        Item {
            id: bottomBarWrap
            Layout.fillWidth: true
            implicitHeight: bottomBar.implicitHeight

            RowLayout {
                id: bottomBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                ModelSelector {
                    service: chat.service
                }

            // Image attach chip: opens the file picker (clipboard paste
            // in the composer is the other ingest path). Same chip
            // shape and hover treatment as the MCP toggle.
            Rectangle {
                id: attachChip
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 34
                implicitHeight: 34
                radius: 8
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)

                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    opacity: attachHover.hovered ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                }

                DIcon {
                    anchors.centerIn: parent
                    name: "attach_file"
                    size: 18
                    color: attachHover.hovered
                           ? Theme.primary : Theme.surfaceVariantText
                    Behavior on color { ColorAnimation { duration: 250 } }
                }

                HoverHandler {
                    id: attachHover
                    cursorShape: Qt.PointingHandCursor
                    onHoveredChanged: attachTip.hovering = hovered
                }

                TapHandler {
                    onTapped: {
                        attachTip.close();
                        composer.attachFromFile();
                    }
                }
            }

            // Native tools switch (web_search / webfetch /
            // take_screenshot): toolbox icon, primary when on. Same chip
            // recipe as the MCP toggle. Sits LEFT of the MCP tools chip:
            // native tools are always available, MCP is per-server.
            Rectangle {
                id: webChip
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 34
                implicitHeight: 34
                radius: 8
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)

                readonly property bool on: chat.service
                    ? chat.service.webToolsEnabled : false

                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    opacity: webHover.hovered ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                }

                DIcon {
                    anchors.centerIn: parent
                    name: "home_repair_service"
                    size: 18
                    filled: webChip.on
                    color: webChip.on || webHover.hovered
                           ? Theme.primary : Theme.surfaceVariantText
                    Behavior on color { ColorAnimation { duration: 250 } }
                }

                HoverHandler {
                    id: webHover
                    cursorShape: Qt.PointingHandCursor
                    onHoveredChanged: webTip.hovering = hovered
                }

                TapHandler {
                    onTapped: {
                        webTip.close();
                        if (chat.service)
                            chat.service.setWebToolsEnabled(
                                !chat.service.webToolsEnabled);
                    }
                }
            }

            // Native shell tool switch: terminal icon. Its own master
            // switch (shell access is not part of the web tools), and
            // error-tinted only while bash is LIVE *and* YOLO is armed —
            // tinting off YOLO alone left the icon red after bash was
            // switched off (the flags persist separately), which read as
            // "bash can't be turned off from here".
            Rectangle {
                id: shellChip
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 34
                implicitHeight: 34
                radius: 8
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)

                readonly property bool on: chat.service
                    ? chat.service.shellEnabled : false
                readonly property bool yolo: chat.service
                    ? chat.service.shellYoloEnabled : false

                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    opacity: shellHover.hovered ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                }

                DIcon {
                    anchors.centerIn: parent
                    name: "terminal"
                    size: 18
                    filled: shellChip.on
                    color: shellChip.on && shellChip.yolo
                           ? Theme.error
                           : (shellChip.on || shellHover.hovered
                              ? Theme.primary : Theme.surfaceVariantText)
                    Behavior on color { ColorAnimation { duration: 250 } }
                }

                HoverHandler {
                    id: shellHover
                    cursorShape: Qt.PointingHandCursor
                    onHoveredChanged: shellTip.hovering = hovered
                }

                TapHandler {
                    onTapped: {
                        shellTip.close();
                        if (chat.service)
                            chat.service.setShellEnabled(
                                !chat.service.shellEnabled);
                    }
                }
            }

            // MCP tools master switch: construction icon, primary when
            // tools are on. Same chip shape and hover treatment as the
            // model selector's zones (overlay fade + pointing cursor).
            Rectangle {
                id: mcpChip
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 34
                implicitHeight: 34
                radius: 8
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)

                readonly property bool on: chat.service
                    ? chat.service.mcpToolsEnabled : false

                Rectangle {
                    anchors.fill: parent
                    radius: parent.radius
                    color: Theme.withAlpha(Theme.surfaceContainerHighest, 0.5)
                    opacity: mcpHover.hovered ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 250 } }
                }

                DIcon {
                    anchors.centerIn: parent
                    name: "construction"
                    size: 18
                    filled: mcpChip.on
                    color: mcpChip.on || mcpHover.hovered
                           ? Theme.primary : Theme.surfaceVariantText
                    Behavior on color { ColorAnimation { duration: 250 } }
                }

                HoverHandler {
                    id: mcpHover
                    cursorShape: Qt.PointingHandCursor
                    onHoveredChanged: mcpTip.hovering = hovered
                }

                TapHandler {
                    onTapped: {
                        mcpTip.close();
                        if (chat.service)
                            chat.service.setMcpToolsEnabled(
                                !chat.service.mcpToolsEnabled);
                    }
                }
            }

                Item { Layout.fillWidth: true }
            }

            // Context usage meter: ring fills with conversation
            // progress; hover opens an opaque token-count pill that
            // overlays the chips to its left (constant layout
            // footprint — narrow panels never re-flow). Pinned to the
            // bar's right edge OUTSIDE the RowLayout so its width is
            // never part of the row's minimum; z keeps it above.
            ContextMeter {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                service: chat.service
                z: 2
            }
        }
    }

    // The save picker: DMS's native browser (QtQuick.Dialogs aborts the
    // whole Quickshell process here). It owns the directory, the final
    // name and the overwrite confirm, so the service only ever writes
    // what the user settled on. Root-level, outside the ColumnLayout: a
    // LazyLoader in a layout would spend spacing even while idle.
    LazyLoader {
        id: saveBrowserLoader
        active: false

        FileBrowserSurfaceModal {
            browserTitle: "Save file"
            browserType: "nexus_save"
            saveMode: true
            defaultFileName: chat.service && chat.service.pendingSave
                ? String(chat.service.pendingSave.name) : "snippet.txt"

            onFileSelected: path => {
                var p = String(path).replace(/^file:\/\//, "");
                try { p = decodeURIComponent(p); }
                catch (e) { /* literal % in the name — keep raw */ }
                if (chat.service) chat.service.completeFileSave(p);
            }
            onRejected: {
                if (chat.service) chat.service.cancelFileSave();
            }
            onDialogClosed: saveBrowserLoader.active = false
        }
    }

    Connections {
        target: chat.service
        // The request lives on the service; this is the only place that
        // knows about the picker. Same open-by-loader pattern as the
        // composer's image browser.
        function onPendingSaveChanged() {
            var req = chat.service ? chat.service.pendingSave : null;
            if (req) {
                saveBrowserLoader.active = true;
                if (saveBrowserLoader.item) saveBrowserLoader.item.open();
            } else if (saveBrowserLoader.item) {
                saveBrowserLoader.item.close();
            }
        }
        // The file viewer rides the same request-on-service shape as the
        // save picker; the viewer is display-only.
        function onPendingViewerChanged() {
            var req = chat.service ? chat.service.pendingViewer : null;
            if (req) fileViewer.open(req);
            else fileViewer.close();
        }
    }

    // Hover tooltips for the composer-bar chips: comic-bubble popups
    // that open above their anchor after a 1s dwell and close when
    // the pointer leaves (or the chip is pressed).
    BubbleTip {
        id: attachTip
        parent: attachChip
        tipText: "Attachments"
    }

    BubbleTip {
        id: mcpTip
        parent: mcpChip
        tipText: "MCP Toolsets"
    }

    BubbleTip {
        id: webTip
        parent: webChip
        tipText: "Enable native tools"
    }

    BubbleTip {
        id: shellTip
        parent: shellChip
        // The tip states what the tap will do, so a red icon is never the
        // only clue about whether bash is live.
        tipText: shellChip.on
            ? (shellChip.yolo
                ? "Bash access on — YOLO runs every command without asking"
                : "Bash access on — tap to turn it off")
            : "Enable bash access"
    }

    // Settings view: fills the panel, on top of the chat, opened from
    // the panel bar's tune button (state: "settings"). Fades in/out on
    // state changes; visible tracks opacity so the view drops out of
    // interaction/rendering once the fade-out lands.
    NexusSettings {
        id: settingsView
        anchors.fill: parent
        opacity: chat.state === "settings" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity {
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }
        service: chat.service
        onDismissRequested: chat.state = "chat"
    }

    // File viewer for the file chips: declared after the settings view so
    // it layers above it. Overlay, not a state — the approval-forced
    // "chat" transition must not fight it. Not a layout child (a
    // ColumnLayout item would spend spacing while idle).
    FileViewer {
        id: fileViewer
        anchors.fill: parent
        service: chat.service
        onCloseRequested: if (chat.service) chat.service.closeFileViewer()
    }
}
