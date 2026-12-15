import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Power menu popup. Mirrors the native Omarchy "System" menu (lock, suspend,
// hibernate, screensaver, logout, reboot, shutdown) and adds the
// Stay Awake / Screensaver switches.
Panel {
  id: root
  moduleName: "vinicgobbi.power"
  ipcTarget: "vinicgobbi.power"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  property string detectedHostname: ""
  readonly property string username: Quickshell.env("USER") || Quickshell.env("LOGNAME") || "user"
  readonly property string hostname: Quickshell.env("HOSTNAME") || root.detectedHostname || Quickshell.env("HOST") || "host"

  FileView {
    path: "/etc/hostname"
    watchChanges: false
    printErrors: false
    onLoaded: root.detectedHostname = String(text() || "").trim()
  }

  property bool stayAwake: false
  property bool screensaverOff: false
  property bool suspendOff: false
  property bool hibernateAvailable: false
  // Omarchy turns system sleep off on machines where it can't resume
  // (omarchy-sleep-disabled, 4.5+); the native menu then hides both.
  property bool sleepDisabled: false

  // Ask before Shutdown / Reboot / Logout. Saved as a bar widget setting.
  readonly property bool confirmEnabled: !!(settings && settings.confirm === true)
  property bool showSettings: false
  property var pendingAction: null
  // Keeps the confirm tile's label while it fades out.
  property var lastPendingAction: null

  // Omarchy 4.5 folded the per-action power binaries into one grouped
  // `omarchy-system <action>` command, the one its own System menu runs (the
  // `omarchy system <action>` dispatcher only forwards to it). Earlier releases
  // still ship the old per-action binaries, so fall back to those.
  function systemCommand(action) {
    return "if command -v omarchy-system >/dev/null 2>&1; then omarchy-system " + action
      + "; else omarchy-system-" + action + "; fi"
  }

  readonly property var topActions: [
    { icon: "󰐥", label: "Shutdown", command: root.systemCommand("shutdown"), destructive: true, confirm: true },
    { icon: "󰜉", label: "Reboot", command: root.systemCommand("reboot"), confirm: true },
    { icon: "󰍃", label: "Logout", command: root.systemCommand("logout"), confirm: true }
  ]
  readonly property var lockAction: { "icon": "󰌾", "label": "Lock", "command": "omarchy-system-lock" }

  // Same visibility rules as the native menu: Suspend hides when the
  // suspend-off toggle is set, Hibernate only when the system supports it,
  // and neither shows while Omarchy has turned system sleep off.
  readonly property var sleepActions: {
    var list = []
    if (!root.suspendOff && !root.sleepDisabled) list.push({ icon: "󰒲", label: "Suspend", command: "systemctl suspend" })
    if (root.hibernateAvailable && !root.sleepDisabled) list.push({ icon: "󰤁", label: "Hibernate", command: "systemctl hibernate" })
    list.push({ icon: "󱄄", label: "Screensaver", command: "omarchy-launch-screensaver force" })
    return list
  }

  readonly property string stateScript: [
    "flag() { \"$@\" >/dev/null 2>&1 && echo 1 || echo 0; }",
    "printf 'stayAwake\\t%s\\n' \"$(omarchy-toggle-idle status | jq -r 'if .enabled then 1 else 0 end')\"",
    "printf 'screensaverOff\\t%s\\n' \"$(flag omarchy-toggle-enabled screensaver-off)\"",
    "printf 'suspendOff\\t%s\\n' \"$(flag omarchy-toggle-enabled suspend-off)\"",
    "printf 'hibernate\\t%s\\n' \"$(flag omarchy-hibernation-available)\"",
    // Missing before 4.5: flag() then reports 0 and nothing changes.
    "printf 'sleepDisabled\\t%s\\n' \"$(flag omarchy-sleep-disabled)\""
  ].join("\n")

  function runAction(command) {
    if (root.bar && typeof root.bar.run === "function") root.bar.run(command)
    root.close()
  }

  function requestAction(action) {
    if (action.confirm && root.confirmEnabled) {
      root.lastPendingAction = action
      root.pendingAction = action
    }
    else root.runAction(action.command)
  }

  function setConfirm(on) {
    if (root.bar && typeof root.bar.run === "function")
      root.bar.run("omarchy bar set vinicgobbi.power confirm " + (on ? "true" : "false") + " --json")
  }

  function refresh() {
    if (!stateProc.running) stateProc.running = true
  }

  function parseState(raw) {
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var parts = lines[i].split("\t")
      if (parts.length < 2) continue
      var on = parts[1].trim() === "1"
      if (parts[0] === "stayAwake") root.stayAwake = on
      else if (parts[0] === "screensaverOff") root.screensaverOff = on
      else if (parts[0] === "suspendOff") root.suspendOff = on
      else if (parts[0] === "hibernate") root.hibernateAvailable = on
      else if (parts[0] === "sleepDisabled") root.sleepDisabled = on
    }
  }

  // Argv arrays only, no shell.
  function runCommand(argv) {
    if (actionProc.running) return false
    actionProc.command = argv
    actionProc.running = true
    return true
  }

  function toggleSwitch(prop, argv) {
    if (actionProc.running) return
    root[prop] = !root[prop]
    runCommand(argv)
  }

  onOpenedChanged: {
    if (opened) refresh()
    else { root.pendingAction = null; root.showSettings = false }
  }
  Component.onCompleted: refresh()

  Process {
    id: stateProc
    command: ["bash", "-c", root.stateScript]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.parseState(text) }
  }

  Process {
    id: actionProc
    onExited: root.refresh()
  }

  Timer { interval: 5000; running: root.opened; repeat: true; onTriggered: root.refresh() }

  implicitWidth: 1
  implicitHeight: 1

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(300))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(6)

          Item {
            width: parent.width
            height: Math.max(userColumn.implicitHeight, aboutButton.implicitHeight)

            Column {
              id: userColumn
              anchors.left: parent.left
              anchors.right: settingsButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                textFormat: Text.PlainText
                text: root.username
                color: Commons.Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                textFormat: Text.PlainText
                text: root.hostname
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                width: parent.width
              }
            }

            PanelActionButton {
              id: settingsButton
              anchors.right: aboutButton.left
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              size: Style.space(32)
              fontSize: Style.font.heading
              iconText: ""
              tooltipText: "Settings"
              foreground: root.showSettings ? Commons.Color.accent : root.foreground
              onClicked: root.showSettings = !root.showSettings
            }

            PanelActionButton {
              id: aboutButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              size: Style.space(32)
              fontSize: Style.font.heading
              iconText: ""
              tooltipText: "About this system"
              foreground: root.foreground
              onClicked: root.runAction("omarchy-launch-about")
            }
          }

          PanelSeparator {
            foreground: root.foreground
          }

          SwitchRow {
            visible: root.showSettings
            label: "Confirm"
            description: "Ask before shutdown, reboot, logout"
            checked: root.confirmEnabled
            onToggled: root.setConfirm(!root.confirmEnabled)
          }

          // Both rows share one slot, so confirming swaps them in place
          // with a fade instead of changing the panel height.
          Item {
            width: parent.width
            height: topRow.implicitHeight

            TileRow {
              id: topRow
              actions: root.topActions
              opacity: root.pendingAction === null ? 1 : 0
              enabled: root.pendingAction === null
              Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
              onActivated: function(action) { root.requestAction(action) }
            }

            TileRow {
              actions: [
                { icon: "\uf00d", label: "Cancel", cancel: true },
                { icon: root.lastPendingAction ? root.lastPendingAction.icon : "", label: root.lastPendingAction ? root.lastPendingAction.label + "?" : "", destructive: true }
              ]
              opacity: root.pendingAction === null ? 0 : 1
              enabled: root.pendingAction !== null
              Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
              onActivated: function(action) {
                var pending = root.pendingAction
                root.pendingAction = null
                if (!action.cancel && pending) root.runAction(pending.command)
              }
            }
          }

          CursorSurface {
            id: lockSurface
            width: column.width
            implicitHeight: Style.space(40)
            foreground: root.foreground
            bordered: true

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: lockSurface.hasCursor = true
              onExited: lockSurface.hasCursor = false
              onClicked: root.runAction(root.lockAction.command)
            }

            Row {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(10)

              Text {
                text: root.lockAction.icon
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                width: Style.space(20)
                horizontalAlignment: Text.AlignHCenter
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                text: root.lockAction.label
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                anchors.verticalCenter: parent.verticalCenter
              }
            }
          }

          TileRow {
            actions: root.sleepActions
            onActivated: function(action) { root.runAction(action.command) }
          }

          PanelSeparator {
            foreground: root.foreground
          }

          Column {
            width: parent.width
            spacing: Style.space(6)

            SwitchRow {
              label: "Stay Awake"
              description: "No idle lock or screensaver"
              checked: root.stayAwake
              onToggled: root.toggleSwitch("stayAwake", ["omarchy-toggle-idle"])
            }

            SwitchRow {
              label: "Screensaver"
              description: "Run the screensaver when idle"
              checked: !root.screensaverOff
              onToggled: root.toggleSwitch("screensaverOff", ["omarchy-toggle-screensaver"])
            }
          }
        }
      }
    }
  }

  component ActionTile: CursorSurface {
    id: tile
    property var action: ({})
    signal activated()

    implicitHeight: Style.space(64)
    foreground: action.destructive ? root.urgent : root.foreground
    bordered: true

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: tile.hasCursor = true
      onExited: tile.hasCursor = false
      onClicked: tile.activated()
    }

    Column {
      anchors.centerIn: parent
      spacing: Style.space(6)

      Text {
        text: tile.action.icon
        color: tile.action.destructive ? root.urgent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
        anchors.horizontalCenter: parent.horizontalCenter
      }

      Text {
        text: tile.action.label
        color: tile.action.destructive ? root.urgent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        anchors.horizontalCenter: parent.horizontalCenter
      }
    }
  }

  component TileRow: Row {
    id: tileRow
    property var actions: []
    signal activated(var action)

    width: parent.width
    spacing: Style.space(6)
    visible: actions.length > 0

    Repeater {
      model: tileRow.actions

      ActionTile {
        required property var modelData
        action: modelData
        width: (tileRow.width - tileRow.spacing * (tileRow.actions.length - 1)) / tileRow.actions.length
        onActivated: tileRow.activated(modelData)
      }
    }
  }

  component SwitchRow: CursorSurface {
    id: switchRow
    property string label: ""
    property string description: ""
    property bool checked: false
    signal toggled()

    width: parent.width
    implicitHeight: Style.space(48)
    foreground: root.foreground
    bordered: true

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: switchRow.hasCursor = true
      onExited: switchRow.hasCursor = false
      onClicked: switchRow.toggled()
    }

    Column {
      anchors.left: parent.left
      anchors.right: knob.left
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(1)

      Text {
        text: switchRow.label
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
        width: parent.width
      }

      Text {
        visible: switchRow.description !== ""
        text: switchRow.description
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
        width: parent.width
      }
    }

    ToggleSwitch {
      id: knob
      anchors.right: parent.right
      anchors.rightMargin: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      checked: switchRow.checked
      interactive: false
      foreground: root.foreground
    }
  }
}
