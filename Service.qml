import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Lockbox's password card. Folio's plugin and the placeholder file ask for it
// over IPC (omarchy-shell jebin2.lockbox unlock PATH RESULT): the card asks
// for the password and runs `lockbox` itself, the password going over stdin
// and never anywhere else, so a wrong one shakes the card and is asked again.
// When a request is settled, the outcome is written as JSON to RESULT, a file
// in the requester's private runtime folder, for the command waiting on it.
Item {
  id: root

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property string fontFamily: Style.font.menuFamily
  property color accent: Commons.Color.polkit.accent
  property color background: Commons.Color.polkit.background
  property color foreground: Commons.Color.polkit.text
  property color border: Commons.Color.polkit.border
  property color borderError: Commons.Color.polkit.borderError
  property var borderSpec: Border.surfaceSpec("polkit", errorFlash ? "border-error" : "border", errorFlash ? borderError : border, Math.max(1, Style.space(2)), "border-alpha")
  property color scrim: Commons.Color.polkit.scrim
  property int contentMargin: Style.spacing.panelPadding
  property int fieldHeight: Math.max(Style.space(42), Style.spacing.controlHeight)

  // The request on the card: { action, path, result }. Others wait in line.
  property var current: null
  property var queue: []
  // "new" asks twice (a first password); "repeat" is the second ask.
  property string step: ""
  property string firstEntry: ""
  property bool submitted: false
  property bool errorFlash: false
  property string errorText: ""
  property int shakeOffset: 0
  // Set once lockbox says the password is right and the long copy started:
  // the card goes, and the outcome is still written when it finishes.
  property bool released: false

  readonly property bool dialogVisible: current !== null && !released
  readonly property string folderName: current ? baseName(current.path) : ""

  function baseName(path) {
    var parts = String(path).replace(/\/+$/, "").split("/")
    return parts[parts.length - 1] || path
  }

  function runtimeDir() {
    return Quickshell.env("XDG_RUNTIME_DIR") || ""
  }

  // Only files in our own runtime folder may be written, whatever IPC says.
  function validResult(file) {
    var base = runtimeDir() + "/lockbox/requests/"
    return runtimeDir() !== "" && file.indexOf(base) === 0 && file.indexOf("/..") < 0 && /^[A-Za-z0-9._-]+$/.test(file.slice(base.length))
  }

  function validPath(path) {
    return typeof path === "string" && path.charAt(0) === "/" && path.indexOf("\n") < 0 && path.length < 4096
  }

  function request(action, path, result) {
    if (!validPath(path)) return "bad path"
    if (result !== "" && !validResult(result)) return "bad result file"
    queue = queue.concat([{ action: action, path: path, result: result }])
    next()
    return "ok"
  }

  ShellIpc {
    target: "jebin2.lockbox"
    function unlock(path: string, result: string): string { return root.request("unlock", path, result) }
    function lockFolder(path: string, result: string): string { return root.request("lock-folder", path, result) }
    function removeLock(path: string, result: string): string { return root.request("remove-lock", path, result) }
  }

  function next() {
    if (current !== null || queue.length === 0) return
    current = queue[0]
    queue = queue.slice(1)
    released = false
    submitted = false
    errorFlash = false
    errorText = ""
    firstEntry = ""
    passwordInput.text = ""
    if (current.action === "lock-folder") {
      // The first locked folder chooses the password, so it is asked twice.
      countProc.running = true
      step = "checking"
    } else {
      step = "ask"
      Qt.callLater(refocus)
    }
  }

  function heading() {
    if (!current) return ""
    if (step === "new") return strings.t("heading.choose").arg(folderName)
    if (step === "repeat") return strings.t("heading.repeat")
    if (current.action === "lock-folder") return strings.t("heading.lock").arg(folderName)
    if (current.action === "remove-lock") return strings.t("heading.remove").arg(folderName)
    return strings.t("heading.unlock").arg(folderName)
  }

  function refocus() {
    if (dialogVisible) passwordInput.forceActiveFocus()
  }

  function submit() {
    if (!current || submitted || step === "checking") return
    var entered = passwordInput.text
    if (entered === "") return
    if (step === "new") {
      firstEntry = entered
      passwordInput.text = ""
      step = "repeat"
      return
    }
    if (step === "repeat" && entered !== firstEntry) {
      firstEntry = ""
      step = "new"
      fail(strings.t("error.mismatch"))
      return
    }
    firstEntry = ""
    submitted = true
    errorFlash = false
    var args = ["lockbox", "--stdin", current.action]
    if (current.action === "lock-folder" && step === "repeat") args.push("--own-password")
    args.push(current.path)
    runner.secret = entered + "\n"
    runner.command = args
    runner.stdinEnabled = true
    runner.running = true
    passwordInput.text = ""
  }

  function fail(message) {
    submitted = false
    errorFlash = true
    errorText = message
    passwordInput.text = ""
    errorTimer.restart()
    shakeAnimation.restart()
    Qt.callLater(refocus)
  }

  function finish(outcome) {
    if (current && current.result !== "") {
      writer.command = ["sh", "-c", "umask 077; printf '%s\\n' \"$2\" > \"$1.tmp\" && mv -f \"$1.tmp\" \"$1\"", "sh", current.result, JSON.stringify(outcome)]
      writer.running = true
    }
    current = null
    step = ""
    released = false
    submitted = false
    errorFlash = false
    passwordInput.text = ""
    Qt.callLater(next)
  }

  function cancel() {
    if (!current || submitted) return
    finish({ cancelled: true })
  }

  Process {
    id: countProc
    command: ["lockbox", "status", "--json"]
    stdout: StdioCollector { id: countOut; waitForEnd: true }
    onExited: function(exitCode) {
      var count = 0
      try { count = JSON.parse(countOut.text || "[]").length } catch (e) { count = 0 }
      root.step = (exitCode === 0 && count === 0) ? "new" : "ask"
      Qt.callLater(root.refocus)
    }
  }

  // The password goes over stdin, never argv, and closing stdin ends it.
  Process {
    id: runner
    property string secret: ""
    stdout: SplitParser {
      onRead: function(line) {
        if (/^(Locking|Removing the lock from) /.test(line)) root.released = true
      }
    }
    stderr: StdioCollector { id: runnerErr; waitForEnd: true }
    onStarted: {
      write(secret)
      secret = ""
      stdinEnabled = false
    }
    onExited: function(exitCode) {
      var err = String(runnerErr.text || "").trim().split("\n").pop().replace(/^lockbox: /, "")
      if (exitCode === 3 && !root.released) {
        root.fail(root.current && root.current.action === "lock-folder" ? strings.t("error.notShared") : strings.t("error.wrong"))
        return
      }
      if (exitCode === 0) root.finish({ ok: true, path: root.current ? root.current.path : "" })
      else root.finish({ ok: false, error: err || strings.t("error.failed") })
    }
  }

  Process { id: writer }

  Timer {
    id: errorTimer
    interval: 1600
    onTriggered: { root.errorFlash = false; root.errorText = "" }
  }

  SequentialAnimation {
    id: shakeAnimation
    NumberAnimation { target: root; property: "shakeOffset"; to: -8; duration: Style.duration(35); easing.type: Easing.OutQuad }
    NumberAnimation { target: root; property: "shakeOffset"; to: 8; duration: Style.duration(50); easing.type: Easing.InOutQuad }
    NumberAnimation { target: root; property: "shakeOffset"; to: 0; duration: Style.duration(55); easing.type: Easing.OutQuad }
  }

  PanelWindow {
    id: panel
    Binding { target: panel.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
    Binding { target: panel.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

    visible: root.dialogVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "jebin2-lockbox"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle { anchors.fill: parent; color: root.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.refocus() }

    BorderSurface {
      id: card
      width: Math.min(Style.space(340), Math.max(Style.space(260), panel.width - Style.gapsOut * 2))
      height: root.fieldHeight + root.contentMargin * 2
      radius: Style.cornerRadius
      anchors.centerIn: parent
      anchors.horizontalCenterOffset: root.shakeOffset
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: root.refocus() }

      Row {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: Style.space(14)

        Text {
          width: Style.space(26)
          height: root.fieldHeight
          textFormat: Text.PlainText
          text: ""
          color: root.errorFlash ? Commons.Color.polkit.textError : root.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.iconLarge
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
        }

        Item {
          width: parent.width - Style.space(40)
          height: root.fieldHeight

          TextInput {
            id: passwordInput
            anchors.fill: parent
            verticalAlignment: TextInput.AlignVCenter
            activeFocusOnPress: true
            clip: true
            font.family: root.fontFamily
            font.pixelSize: Style.font.iconLarge
            echoMode: TextInput.Password
            passwordCharacter: "•"
            color: root.errorFlash ? Commons.Color.polkit.textError : root.foreground
            cursorVisible: activeFocus && !root.submitted && !root.errorFlash
            readOnly: root.submitted || root.errorFlash || root.step === "checking"
            enabled: root.dialogVisible
            onAccepted: root.submit()
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Escape) { root.cancel(); event.accepted = true }
            }
          }

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.errorFlash ? root.errorText : (root.submitted ? strings.t("field.checking") : strings.t("field.password"))
            color: root.errorFlash ? Commons.Color.polkit.textError : root.foreground
            opacity: root.errorFlash ? 1 : 0.36
            font.family: root.fontFamily
            font.pixelSize: root.errorFlash ? Style.font.body : Style.font.iconLarge
            elide: Text.ElideRight
            visible: passwordInput.text.length === 0
          }
        }
      }
    }

    Rectangle {
      width: Math.min(Math.ceil(headingText.implicitWidth) + Style.space(24), Math.max(0, panel.width - Style.gapsOut * 2))
      height: Math.max(Style.space(28), Math.ceil(headingText.implicitHeight) + Style.space(10))
      anchors.horizontalCenter: card.horizontalCenter
      anchors.bottom: card.top
      anchors.bottomMargin: Style.space(10)
      radius: Style.cornerRadius
      color: root.background

      Text {
        id: headingText
        textFormat: Text.PlainText
        anchors.centerIn: parent
        width: Math.min(implicitWidth, parent.width - Style.space(24))
        text: root.heading()
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideMiddle
      }
    }

    Rectangle {
      width: Math.ceil(cancelText.implicitWidth) + Style.space(24)
      height: Math.max(Style.space(28), Math.ceil(cancelText.implicitHeight) + Style.space(10))
      anchors.horizontalCenter: card.horizontalCenter
      anchors.top: card.bottom
      anchors.topMargin: Style.space(10)
      radius: Style.cornerRadius
      visible: !root.submitted
      color: cancelMouse.containsMouse ? Qt.tint(root.background, Style.hoverFillFor(root.foreground, root.accent)) : root.background

      Text {
        id: cancelText
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: strings.t("cancel")
        color: root.foreground
        opacity: cancelMouse.containsMouse ? 1.0 : 0.72
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      MouseArea {
        id: cancelMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.cancel()
      }
    }
  }
}
