import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Starts the program, and hides Omarchy's own background only while the globe is on screen.
// However the program stops, and whenever this plugin does, the background comes back.
Item {
  id: root
  visible: false

  property bool drawing: false

  // One call at a time, always with the newest answer, and again if the shell was not ready for it.
  function tell() {
    if (teller.running) return
    teller.told = drawing
    teller.running = true
  }

  onDrawingChanged: tell()

  Process {
    id: teller
    property bool told: false
    command: ["omarchy-shell", "background", "setSuspended", told ? "true" : "false"]
    onExited: function(code) {
      if (code !== 0) retry.start()
      else if (told !== root.drawing) Qt.callLater(root.tell)
    }
  }

  Timer {
    id: retry
    interval: 2000
    onTriggered: root.tell()
  }

  // Without the unit, as after a build that was not installed, the program is started by itself.
  Component.onCompleted: Quickshell.execDetached(["sh", "-c",
    "systemctl --user start geos-visualization-background.service 2>/dev/null || exec geos-visualization-background"])

  // Also runs when the shell restarts or reloads the plugin. Only a plugin that is off stops the program.
  Component.onDestruction: Quickshell.execDetached(["sh", "-c",
    "omarchy-shell -q background setSuspended false\n" +
    "plugins=$(omarchy-shell shell listPlugins) || exit 0\n" +
    "printf %s \"$plugins\" | jq -e 'any(.[]; .id == \"geos-visualization-background\" and .enabled)' >/dev/null && exit 0\n" +
    "geos-visualization-background quit"])

  // Says "drawing" and "gone" as the program comes and goes, and waits without polling.
  Process {
    id: watcher
    command: ["geos-visualization-background", "watch"]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.drawing = line === "drawing" }
    }
    onExited: {
      root.drawing = false
      again.start()
    }
  }

  Timer {
    id: again
    interval: 10000
    onTriggered: watcher.running = true
  }

  // A theme's intro video gives the desktop back to Omarchy's background when it ends, which would then lie over the globe.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (root.drawing && event.name === "openlayer" && event.data === "omarchy-background") root.tell()
    }
  }
}
