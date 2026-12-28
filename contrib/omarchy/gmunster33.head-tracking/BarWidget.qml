import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// AirPods head tracking: starts and stops mousepods.service and tunes it over its loopback API.
BarWidget {
  id: root
  moduleName: "gmunster33.head-tracking"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string api: "http://127.0.0.1:8737"
  property bool popupOpen: false
  property bool running: false        // the service answers
  property bool connected: false
  property bool live: false           // motion data is arriving
  property bool calibrated: true
  property bool joystickError: false
  property int rate: 0
  property string pending: ""         // "start" | "stop" while systemd works
  property bool failed: false
  property real yaw: 0
  property real pitch: 0
  property var battery: []
  property var sim: ({})
  property var tuning: ({})
  property var request: null
  property int settleTicks: 0

  function close() { popupOpen = false }

  function num(value, fallback, low, high) {
    var n = Number(value)
    return isFinite(n) && value !== null && value !== undefined ? Math.max(low, Math.min(high, n)) : fallback
  }

  function apply(d) {
    connected = d.connected === true
    live = d.live === true
    calibrated = d.calibrated === true
    joystickError = !!(d.joystick && d.joystick.error)
    rate = num(d.rate, 0, 0, 1000)
    var p = Array.isArray(d.pose) ? d.pose : []
    yaw = num(p[0], 0, -180, 180)
    pitch = num(p[1], 0, -180, 180)
    battery = (Array.isArray(d.battery) ? d.battery : []).slice(0, 4).filter(function(b) {
      return b && ["left", "right", "case", "single"].indexOf(b.part) >= 0
    }).map(function(b) { return { part: b.part, level: num(b.level, 0, 0, 100) } })
    if (settleTicks > 0) { settleTicks--; return }   // a change just sent is still being applied
    sim = d.sim || {}
    tuning = d.opentrack || {}
  }

  function poll() {
    if (request) return
    var x = new XMLHttpRequest()
    request = x
    watchdog.restart()
    x.onreadystatechange = function() {
      if (x.readyState !== XMLHttpRequest.DONE || root.request !== x) return
      root.request = null
      watchdog.stop()
      var d = null
      if (x.status === 200 && x.responseText.length < 20000) {
        try { d = JSON.parse(x.responseText) } catch (e) { d = null }
      }
      root.running = !!d
      if (d) root.apply(d)
      else { root.connected = false; root.live = false; root.battery = [] }
      if ((root.pending === "start" && root.running) || (root.pending === "stop" && !root.running)) root.pending = ""
    }
    x.open("GET", api + "/api/panel")
    x.send()
  }

  function post(path, body) {
    var x = new XMLHttpRequest()
    x.open("POST", api + path)
    x.setRequestHeader("Content-Type", "application/json")
    x.send(JSON.stringify(body))
  }

  function recenter() { if (running) post("/api/cmd", { cmd: "recenter" }) }

  function setSim(values) {
    sim = Object.assign({}, sim, values)
    settleTicks = 5
    post("/api/opentrack", { joystick: values })
  }

  function setTuning(values) {
    tuning = Object.assign({}, tuning, values)
    settleTicks = 5
    post("/api/opentrack", values)
  }

  function toggleService() {
    if (service.running || pending !== "") return
    failed = false
    pending = running ? "stop" : "start"
    service.command = ["systemctl", "--user", pending, "mousepods.service"]
    service.running = true
    giveUp.restart()
  }

  function openPage(page) {
    openUrl.command = ["xdg-open", api + "/#" + page]
    openUrl.startDetached()
    close()
  }

  function statusText() {
    if (failed) return strings.t("failed")
    if (pending === "start") return strings.t("starting")
    if (pending === "stop") return strings.t("stopping")
    if (!running) return strings.t("off")
    if (joystickError) return strings.t("joystickError")
    if (!connected) return strings.t("waiting")
    if (!live) return strings.t("noMotion")
    return strings.t("tracking").arg(Commons.I18n.formatNumber(rate))
  }

  Component.onCompleted: poll()
  onPopupOpenChanged: if (popupOpen) poll()

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: service
    onExited: function(code) {
      if (code !== 0) { root.failed = true; root.pending = "" }
      root.poll()
    }
  }
  Process { id: openUrl }

  // Quick while the card is open or the service is changing, slow while tracking, off otherwise.
  Timer {
    interval: root.popupOpen ? 150 : root.pending !== "" ? 500 : 5000
    repeat: true
    running: root.popupOpen || root.running || root.pending !== ""
    onTriggered: root.poll()
  }
  Timer { id: watchdog; interval: 3000; onTriggered: { var x = root.request; root.request = null; if (x) x.abort(); root.running = false } }
  Timer { id: giveUp; interval: 15000; onTriggered: if (root.pending !== "") { root.pending = ""; root.failed = true } }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󱍐"
    dimmed: !root.running
    active: root.running && !root.live
    tooltipText: strings.t(!root.running ? "tooltip.off" : root.live ? "tooltip.on" : "tooltip.wait")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.recenter()
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        height: Math.max(heading.implicitHeight, power.implicitHeight)
        Column {
          id: heading
          anchors.left: parent.left
          anchors.right: power.left
          anchors.verticalCenter: parent.verticalCenter
          Text {
            textFormat: Text.PlainText
            text: strings.t("title")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          Text {
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: root.statusText()
            color: Commons.Color.popups.text
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }
        ToggleSwitch {
          id: power
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          checked: root.pending === "start" || (root.running && root.pending !== "stop")
          busy: root.pending !== ""
          foreground: Commons.Color.popups.text
          onToggled: root.toggleService()
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(10)
        visible: root.running

        Text {
          visible: root.battery.length > 0
          textFormat: Text.PlainText
          text: root.battery.map(function(b) {
            return strings.t("part." + b.part).arg(Commons.I18n.formatNumber(b.level))
          }).join("  ·  ")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        // Where the head points, within the range that gives full view movement.
        Rectangle {
          id: field
          width: parent.width
          height: Style.space(84)
          radius: Style.cornerRadius
          color: Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
          opacity: root.live ? 1 : 0.45
          Rectangle { anchors.centerIn: parent; width: parent.width; height: 1; color: Commons.Color.popups.text; opacity: 0.15 }
          Rectangle { anchors.centerIn: parent; width: 1; height: parent.height; color: Commons.Color.popups.text; opacity: 0.15 }
          Rectangle {
            width: Style.space(12)
            height: width
            radius: width / 2
            color: Commons.Color.accent
            x: (field.width - width) / 2 * (1 + root.num(root.yaw / root.num(root.sim.full_yaw_deg, 180, 5, 180), 0, -1, 1))
            y: (field.height - height) / 2 * (1 - root.num(root.pitch / root.num(root.sim.full_pitch_deg, 90, 5, 180), 0, -1, 1))
          }
          Text {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: Style.space(6)
            textFormat: Text.PlainText
            text: strings.t("pose").arg(Commons.I18n.formatNumber(Math.round(root.yaw))).arg(Commons.I18n.formatNumber(Math.round(root.pitch)))
            color: Commons.Color.popups.text
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        Text {
          visible: root.connected && !root.calibrated
          width: parent.width
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
          text: strings.t("uncalibrated")
          color: Commons.Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Row {
          width: parent.width
          spacing: Style.space(8)
          Button { width: (parent.width - parent.spacing) / 2; bordered: true; foreground: Commons.Color.popups.text; text: strings.t("recenter"); onClicked: root.recenter() }
          Button { width: (parent.width - parent.spacing) / 2; bordered: true; foreground: Commons.Color.popups.text; text: strings.t("calibrate"); onClicked: root.openPage("calib") }
        }

        SettingRow {
          width: parent.width; bar: root.bar; label: strings.t("yaw"); suffix: strings.t("degrees")
          minimum: 10; maximum: 180; step: 5; integer: true
          value: root.num(root.sim.full_yaw_deg, 180, 10, 180)
          onCommitted: function(v) { root.setSim({ full_yaw_deg: v }) }
        }
        SettingRow {
          width: parent.width; bar: root.bar; label: strings.t("pitch"); suffix: strings.t("degrees")
          minimum: 10; maximum: 90; step: 5; integer: true
          value: root.num(root.sim.full_pitch_deg, 90, 10, 90)
          onCommitted: function(v) { root.setSim({ full_pitch_deg: v }) }
        }
        SettingRow {
          width: parent.width; bar: root.bar; label: strings.t("curve"); suffix: strings.t("percent")
          minimum: 0; maximum: 100; step: 5; integer: true
          value: (root.num(root.sim.curve_yaw, 1, 1, 3) - 1) * 50
          onCommitted: function(v) { root.setSim({ curve_yaw: 1 + v / 50, curve_pitch: 1 + v / 50 }) }
        }
        SettingRow {
          width: parent.width; bar: root.bar; label: strings.t("deadzone"); suffix: strings.t("degrees"); decimals: 1
          minimum: 0; maximum: 10; step: 0.5
          value: root.num(root.sim.deadzone_deg, 0, 0, 10)
          onCommitted: function(v) { root.setSim({ deadzone_deg: Math.round(v * 2) / 2 }) }
        }
        SettingRow {
          width: parent.width; bar: root.bar; label: strings.t("smoothing"); suffix: strings.t("percent")
          minimum: 0; maximum: 100; step: 5; integer: true
          value: root.num(root.tuning.smoothing, 0.2, 0, 1) * 100
          onCommitted: function(v) { root.setTuning({ smoothing: v / 100 }) }
        }

        Row {
          width: parent.width
          spacing: Style.space(8)
          Button { width: (parent.width - parent.spacing) / 2; bordered: true; foreground: Commons.Color.popups.text; fontSize: Style.font.bodySmall; selected: root.tuning.invert_yaw === true; text: strings.t("invertYaw"); onClicked: root.setTuning({ invert_yaw: !selected }) }
          Button { width: (parent.width - parent.spacing) / 2; bordered: true; foreground: Commons.Color.popups.text; fontSize: Style.font.bodySmall; selected: root.tuning.invert_pitch === true; text: strings.t("invertPitch"); onClicked: root.setTuning({ invert_pitch: !selected }) }
        }

        Button { width: parent.width; foreground: Commons.Color.popups.text; fontSize: Style.font.bodySmall; text: strings.t("more"); onClicked: root.openPage("sims") }
      }
    }
  }
}
