import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Coffer in the bar: a lock that opens while any folder is unlocked, and a
// small menu to unlock or lock each one, or remove its lock. State is read
// straight from the registry and the mount table, so showing it runs no
// commands.
BarWidget {
  id: root
  moduleName: "jebin2.coffer"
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
  readonly property string lockIcon: "\u{F033E}"
  readonly property string unlockIcon: "\u{F0FC6}"
  readonly property string removeIcon: "\u{F16B3}"
  function close() { popupOpen = false }

  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/omarchy-coffer"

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
      const boxes = JSON.parse(text).coffers || {}
      for (const path in boxes)
        if (typeof path === "string" && path.charAt(0) === "/" && boxes[path] && boxes[path].state === "ok")
          paths.push(path)
    } catch (e) {
      paths = []
    }
    paths.sort(function(a, b) { return baseName(a).localeCompare(baseName(b)) })
    registered = paths.slice(0, 200)
  }

  function readMounts(text) {
    var found = {}
    var lines = String(text).split("\n")
    for (let i = 0; i < lines.length; ++i) {
      const fields = lines[i].split(" ")
      if (fields.length > 2 && fields[2] === "fuse.gocryptfs")
        found[unescapeMount(fields[1])] = true
    }
    mounted = found
  }

  FileView {
    path: root.configDir + "/coffers.json"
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
    if (folder.unlocked) run(["coffer", "lock", folder.path])
    else run(["omarchy-shell", "jebin2.coffer", "unlock", folder.path, ""])
    root.close()
  }

  // Decrypting can take minutes, so it runs on its own and leaves `action`
  // free. coffer reports progress itself; an early refusal (a file is open,
  // say) comes back as JSON and is shown as a notification.
  function removeLock(folder) {
    Quickshell.execDetached(["sh", "-c",
      "err=$(coffer gui remove-lock \"$1\" | jq -r '.error // empty'); [ -z \"$err\" ] || notify-send -a Coffer -i folder-locked Coffer \"$err\"",
      "sh", folder.path])
    root.close()
  }

  // A folder's name with its actions as icons at the end: lock or unlock,
  // whichever fits, and remove the lock. A click on the name locks or unlocks
  // too. Under the pointer the name gives way to what a click there does.
  component FolderRow: Rectangle {
    id: row
    property string name: ""
    property string toggleIcon: ""
    property string toggleText: ""
    property string removeText: ""
    property string removeIcon: ""
    property bool lit: false
    property bool removeHovered: false
    property bool toggleHovered: false
    readonly property color foreground: Commons.Color.popups.text
    readonly property real buttonsWidth: toggleButton.width * 2 + Style.space(4)
    // Room for the longest label, so the menu keeps its width on hover.
    readonly property real contentWidth: Math.max(nameSize.width, toggleSize.width, removeSize.width) + buttonsWidth + Style.spacing.controlPaddingX * 3
    signal toggled()
    signal removed()

    width: parent ? parent.width : 0
    height: visible ? Math.max(Style.spacing.popupRowHeight, toggleButton.height + Style.space(4)) : 0
    radius: Style.cornerRadius
    color: rowMouse.containsMouse ? Style.hoverFill : "transparent"

    TextMetrics { id: nameSize; font: label.font; text: row.name }
    TextMetrics { id: toggleSize; font: label.font; text: row.toggleText }
    TextMetrics { id: removeSize; font: label.font; text: row.removeText }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: row.toggled()
    }

    Text {
      id: label
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: buttons.left
      anchors.leftMargin: Style.spacing.controlPaddingX
      anchors.rightMargin: Style.spacing.controlPaddingX
      elide: Text.ElideMiddle
      textFormat: Text.PlainText
      text: row.removeHovered ? row.removeText : (row.toggleHovered || rowMouse.containsMouse ? row.toggleText : row.name)
      color: row.lit ? Commons.Color.accent : row.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Row {
      id: buttons
      anchors.verticalCenter: parent.verticalCenter
      anchors.right: parent.right
      anchors.rightMargin: Style.space(4)
      spacing: Style.space(4)

      PanelActionButton {
        id: toggleButton
        iconText: row.toggleIcon
        foreground: row.foreground
        onHovered: function(isHovered) { row.toggleHovered = isHovered }
        onClicked: row.toggled()
      }

      PanelActionButton {
        // Keeps its place when unused, so the lock icons line up.
        enabled: row.removeText !== ""
        opacity: enabled ? 1 : 0
        iconText: row.removeIcon
        foreground: row.foreground
        hoverColor: Commons.Color.urgent
        onHovered: function(isHovered) { row.removeHovered = isHovered }
        onClicked: row.removed()
      }
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.unlockedCount > 0 ? root.unlockIcon : root.lockIcon
    active: root.unlockedCount > 0
    tooltipText: root.folders.length === 0
      ? strings.t("tooltip.none")
      : (root.unlockedCount > 0 ? strings.tn("tooltip.unlocked", root.unlockedCount).arg(Commons.I18n.formatNumber(root.unlockedCount))
                                : strings.t("tooltip.allLocked"))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton && root.unlockedCount > 0) root.run(["coffer", "lock", "--all"])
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

    // Scrolls when there are more folders than fit.
    Flickable {
      anchors.fill: parent
      contentWidth: width
      contentHeight: menu.implicitHeight
      clip: true
      interactive: contentHeight > height
      boundsBehavior: Flickable.StopAtBounds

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
          FolderRow {
            required property var modelData
            name: modelData.name
            lit: modelData.unlocked
            toggleIcon: modelData.unlocked ? root.lockIcon : root.unlockIcon
            toggleText: (modelData.unlocked ? strings.t("menu.lock") : strings.t("menu.unlock")).arg(modelData.name)
            removeText: strings.t("menu.remove").arg(modelData.name)
            removeIcon: root.removeIcon
            onContentWidthChanged: menu.widest = Math.max(menu.widest, contentWidth)
            onToggled: root.toggle(modelData)
            onRemoved: root.removeLock(modelData)
          }
        }

        PanelSeparator {
          visible: root.unlockedCount > 1
          foreground: Commons.Color.popups.text
        }

        FolderRow {
          visible: root.unlockedCount > 1
          name: strings.t("menu.lockAll")
          toggleIcon: root.lockIcon
          toggleText: name
          onContentWidthChanged: menu.widest = Math.max(menu.widest, contentWidth)
          onToggled: { root.run(["coffer", "lock", "--all"]); root.close() }
        }
      }
    }
  }
}
