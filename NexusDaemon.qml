import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import "./src/services"
import "./src/components"

Item {
    id: root

    property var pluginService: null
    property string pluginId: "nexusAi"

    // Resolve which screen's panel to open: the focused monitor (mode
    // "focused") or the pinned monitor (mode "specific"), matched against
    // the per-screen panel instances. Falls back to the first screen when
    // the target is missing (unplugged) or unresolvable.
    function _targetPanel() {
        var insts = variants.instances;
        if (insts.length === 0) return null;
        var name = nexusService.panelScreenMode === "focused"
            ? CompositorService.getFocusedScreenName()
            : nexusService.panelScreen;
        if (name) {
            for (var i = 0; i < insts.length; i++) {
                var md = insts[i].modelData;
                if (md && md.name === name) return insts[i];
            }
        }
        return insts[0];
    }

    function toggle() {
        var panel = _targetPanel();
        if (panel) panel.toggle();
    }

    IpcHandler {
        target: "nexus"

        function toggle(): string {
            root.toggle();
            return "NEXUS_TOGGLE_SUCCESS";
        }
    }

    NexusService {
        id: nexusService
        pluginId: root.pluginId
    }

    // One panel per screen; docked or floating per nexusService.panelMode.
    Variants {
        id: variants
        model: Quickshell.screens

        delegate: NexusPanel {
            id: nexusPanel
            panelOnLeft: nexusService.panelEdge === "left"
            service: nexusService
            content: NexusChat {
                service: nexusService
                panel: nexusPanel
            }
        }
    }
}
