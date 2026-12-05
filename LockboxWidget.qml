import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Lockbox in the bar: a lock that opens while any folder is unlocked, and a
// small menu to unlock or lock each one. State is read straight from the
// registry and the mount table, so showing it runs no commands.
BarWidget {
  id: root
  moduleName: "jebin2.lockbox"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property var registered: []
  property var mounted: ({})
  // Every locked folder: { path, name, unlocked }.
  readonly property var folders: registered.map(function(path) {
    return { path: path, name: baseName(path), unlocked: mounted[path] === true }
  })
  readonly property int unlockedCount: folders.filter(function(f) { return f.unlocked }).length
  property bool popupOpen: false
  function close() { popupOpen = false }

  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/omarchy-lockbox"

  function baseName(path) {
    var parts = String(path).split("/")
    return parts[parts.length - 1] || path
  }

  // /proc/self/mounts writes space, tab, newline and backslash as octal.
  function unescapeMount(text) {
    return text.replace(/\\([0-7]{3})/g, function(m, code) { return String.fromCharCode(parseInt(code, 8)) })
  }

  function readRegistry(text) {
    var paths = []
    try {
      var boxes = JSON.parse(text).lockboxes || {}
      for (var path in boxes)
        if (typeof path === "string" && path.charAt(0) === "/" && boxes[path] && boxes[path].state === "ok")
          paths.push(path)
    } catch (e) {
      paths = []
    }
    paths.sort(function(a, b) { return baseName(a).localeCompare(baseName(b)) })
    registered = paths.slice(0, 200) + " cfg=" + root.configDir)
  }

  function readMounts(text) {
    var found = {}
    var lines = String(text).split("\n")
    for (var i = 0; i < lines.length; ++i) {
      var fields = lines[i].split(" ")
      if (fields.length > 2 && fields[2] === "fuse.gocryptfs")
        found[unescapeMount(fields[1])] = true
    }
    mounted = found.length + " text=" + String(text).length)
  }

  FileView {
    path: root.configDir + "/lockboxes.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.readRegistry(text())
    onLoadFailed: root.readRegistry("{}")
    onFileChanged: reload()
  }

  FileView {
    id: mounts
    path: "/proc/self/mounts"
    blockLoading: true
    printErrors: false
    onLoaded: root.readMounts(text())
  }

  // Unlocking happens elsewhere (Folio, the terminal), and idle locks come
  // from gocryptfs itself, so look again now and then: only while there are
  // locked folders, and reading a file rather than running anything.
  Timer {
    interval: root.popupOpen ? 1000 : 3000
    running: root.registered.length > 0
    repeat: true
    onTriggered: mounts.reload()
  }

  Process { id: action }

  function run(command) {
    if (action.running) return
    action.command = command
    action.running = true
    refreshSoon.restart()
  }

  Timer { id: refreshSoon; interval: 600; onTriggered: mounts.reload() }

  function toggle(folder) {
    if (folder.unlocked) run(["lockbox", "lock", folder.path])
    else run(["omarchy-shell", "jebin2.lockbox", "unlock", folder.path, ""])
    root.close()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.unlockedCount > 0 ? "\u{F0FC6}" : "\u{F033E}"
    active: root.unlockedCount > 0
    tooltipText: root.folders.length === 0
      ? strings.t("tooltip.none")
      : (root.unlockedCount > 0 ? strings.tn("tooltip.unlocked", root.unlockedCount).arg(Commons.I18n.formatNumber(root.unlockedCount))
                                : strings.t("tooltip.allLocked"))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton && root.unlockedCount > 0) root.run(["lockbox", "lock", "--all"])
      else { mounts.reload(); root.popupOpen = !root.popupOpen }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    padding: Style.space(8)
    contentWidth: popup.fittedContentWidth(Math.max(Style.space(200), menu.widest))
    contentHeight: popup.fittedContentHeight(menu.implicitHeight, Style.space(420))

    Column {
      id: menu
      width: parent.width
      spacing: Style.space(2)
      property real widest: 0

      Text {
        visible: root.folders.length === 0
        width: parent.width
        leftPadding: Style.spacing.controlPaddingX
        rightPadding: Style.spacing.controlPaddingX
        topPadding: Style.space(6)
        bottomPadding: Style.space(6)
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        text: strings.t("menu.none")
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Repeater {
        model: root.folders
        PopupMenuRow {
          required property var modelData
          text: (modelData.unlocked ? strings.t("menu.lock") : strings.t("menu.unlock")).arg(modelData.name)
          onContentWidthChanged: menu.widest = Math.max(menu.widest, contentWidth)
          onTriggered: root.toggle(modelData)
        }
      }

      PopupMenuRow {
        visible: root.unlockedCount > 1
        text: strings.t("menu.lockAll")
        onContentWidthChanged: menu.widest = Math.max(menu.widest, contentWidth)
        onTriggered: { root.run(["lockbox", "lock", "--all"]); root.close() }
      }
    }
  }
}
