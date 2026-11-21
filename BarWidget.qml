import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui

// Bar widget: Telegram paper airplane icon that opens the OmarGram panel.
// The panel loads on first use. What must work before that lives here: the IPC target the
// daemon and notifications call ("refresh", "chat <id>") and the unread badge.
BarWidget {
  id: root
  moduleName: "omargram"

  readonly property var panel: panelLoader.item
  property var pendingPanelCalls: []

  // Runs action(panel) now, or once the panel has loaded
  function withPanel(action) {
    if (panel) action(panel)
    else {
      pendingPanelCalls.push(action)
      panelLoader.active = true
    }
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  function refresh() {
    if (panel && panel.refresh) panel.refresh()
    else if (!badgeProc.running) badgeProc.running = true
  }

  function togglePanel() { withPanel(function(p) { p.toggle() }) }
  function openChat(chatId) { withPanel(function(p) { p.openChat(chatId) }) }
  function open() { withPanel(function(p) { p.openFromHotkey() }) }
  function close() { if (panel && panel.close) panel.close() }

  readonly property bool opened: panel ? panel.opened === true : false
  readonly property bool popoutSwitchClosing: panel ? panel.popoutSwitchClosing === true : false

  function closeForPopoutSwitch() {
    if (panel) panel.closeForPopoutSwitch()
  }

  // Before the panel loads, the badge comes from the daemon's status: at startup, when the
  // daemon reports a new message or a read (IPC "refresh"), and once a minute in between
  property int idleUnread: 0
  readonly property int unreadCount: panel ? panel.unreadCount : idleUnread

  Process {
    id: badgeProc
    command: [Qt.resolvedUrl("omargram_sock.sh").toString().replace("file://", ""), "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(text || "{}")
          if (d.running === true) root.idleUnread = d.authorized === true ? (Number(d.unread_total) || 0) : 0
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: 60000
    running: !root.panel
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!badgeProc.running) badgeProc.running = true
  }

  IpcHandler {
    target: "omargram"
    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.togglePanel() }
    function chat(chatId: string) { root.openChat(chatId) }
    function refresh() { root.refresh() }
  }

  visible: true
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: false
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(function() {
        root.injectPanel()
        var actions = root.pendingPanelCalls
        root.pendingPanelCalls = []
        for (var i = 0; i < actions.length; i++) actions[i](panelLoader.item)
      })
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.iconSlot
    tooltipText: root.unreadCount > 0
      ? "OmarGram (" + root.unreadCount + " unread)"
      : "OmarGram"

    iconComponent: Component {
      Item {
        anchors.fill: parent

        Text {
          anchors.centerIn: parent
          text: ""
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.bar.iconFont
          color: root.opened
            ? (root.bar && root.bar.activeColor ? root.bar.activeColor : Color.accent)
            : (root.bar ? root.bar.foreground : Color.foreground)
        }

        Rectangle {
          z: 10
          visible: root.unreadCount > 0
          width: Style.space(6)
          height: Style.space(6)
          radius: width / 2
          color: (root.bar && root.bar.activeColor) ? root.bar.activeColor : Color.accent
          border.width: 1
          border.color: (root.bar && root.bar.background) ? root.bar.background : Color.background
          anchors.top: parent.top
          anchors.topMargin: Style.space(1)
          anchors.right: parent.right
          anchors.rightMargin: Style.space(1)
        }
      }
    }

    onPressed: function(b) {
      if (!root.bar) return
      if (b === Qt.RightButton) root.refresh()
      else if (b === Qt.MiddleButton) root.refresh()
      else root.togglePanel()
    }
  }
}
