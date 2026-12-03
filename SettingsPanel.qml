import QtQuick
// Settings panel for the ThinkPad Pointer bar widget.
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "rolo.thinkpad-pointer"
  ipcTarget: "rolo.thinkpad-pointer"
  manageIpc: false
  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color accent: Commons.Color.accent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  property string activeRole: "mouse"
  property var status: ({
    roles: {
      mouse: { devices: [] },
      trackpad: { devices: [] },
      trackpoint: { devices: [] }
    }
  })
  property var selectedNames: ({})
  property bool isSaving: false
  property string statusNote: ""

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function scriptPath() {
    return Qt.resolvedUrl("pointer_ctl.py").toString().replace(/^file:\/\//, "")
  }

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function roleData() {
    return root.status && root.status.roles ? root.status.roles[root.activeRole] : null
  }

  function devicesForRole() {
    var data = roleData()
    return data && data.devices ? data.devices : []
  }

  function selectedDevice() {
    var devices = devicesForRole()
    if (!devices.length) return null
    var data = roleData()
    var selectedName = root.selectedNames[root.activeRole] || (data ? data.selected : "")
    for (var i = 0; i < devices.length; i++) {
      if (devices[i].name === selectedName) return devices[i]
    }
    return devices[0]
  }

  function stepDevice(direction) {
    var devices = devicesForRole()
    if (devices.length < 2) return
    var selected = selectedDevice()
    var index = 0
    for (var i = 0; i < devices.length; i++) {
      if (selected && devices[i].name === selected.name) {
        index = i
        break
      }
    }
    index = (index + direction + devices.length) % devices.length
    var selection = {}
    for (var role in root.selectedNames) selection[role] = root.selectedNames[role]
    selection[root.activeRole] = devices[index].name
    root.selectedNames = selection
  }

  function applySetting(field, value) {
    var device = selectedDevice()
    if (!device || root.isSaving || (field !== "sensitivity" && field !== "accel_profile" && field !== "natural_scroll")) return

    root.isSaving = true
    root.statusNote = ""
    var args = ["python3", root.scriptPath(), "apply", "--device", device.name]
    if (field === "sensitivity") args.push("--sensitivity", String(value))
    else if (field === "accel_profile") args.push("--accel-profile", String(value))
    else if (field === "natural_scroll") args.push("--natural-scroll", value ? "true" : "false")
    applyProc.command = args
    applyProc.running = true
  }

  function roleLabel(role) {
    return strings.t("roles." + role)
  }

  function roleTabLabel(role) {
    return strings.t("tabs." + role)
  }

  function formatSensitivity(value) {
    return strings.t("sensitivity.value").arg(Commons.I18n.formatNumber(Number(value) || 0, 2))
  }

  Timer {
    interval: 3000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProc
    running: true
    command: ["python3", root.scriptPath(), "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          root.status = JSON.parse(text || "{}")
        } catch (e) {
          // Leave the last valid device list visible on transient failures.
        }
      }
    }
  }

  Process {
    id: applyProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.isSaving = false
        var result = {}
        try {
          result = JSON.parse(text || "{}")
        } catch (e) {
          result = {}
        }
        if (result.success) {
          root.statusNote = result.pending ? strings.t("status.pending") : strings.t("status.saved")
        } else {
          root.statusNote = strings.t("status.error")
        }
        root.refresh()
        clearStatusTimer.restart()
      }
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if ((text || "").trim() !== "") {
          root.isSaving = false
          root.statusNote = strings.t("status.error")
          clearStatusTimer.restart()
        }
      }
    }
  }

  Timer {
    id: clearStatusTimer
    interval: 3500
    onTriggered: root.statusNote = ""
  }

  PopupCard {
    id: popup
    anchorItem: root.anchorItem
    bar: root.bar
    owner: root.barIdentity
    open: root.opened
    contentWidth: Style.space(390)
    contentHeight: Style.space(root.activeRole === "trackpad" ? 470 : 420)

    ColumnLayout {
      anchors.fill: parent
      spacing: Style.space(12)

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(10)

        Text {
          text: "󰍽"
          textFormat: Text.PlainText
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.space(28)
          font.bold: true
          Layout.alignment: Qt.AlignVCenter
        }

        ColumnLayout {
          spacing: Style.space(2)

          Text {
            text: strings.t("title")
            textFormat: Text.PlainText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            text: root.roleLabel(root.activeRole)
            textFormat: Text.PlainText
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Item {
          Layout.fillWidth: true
        }

        BorderSurface {
          Layout.alignment: Qt.AlignRight
          implicitWidth: Style.space(34)
          implicitHeight: Style.space(34)
          radius: Style.cornerRadius
          color: refreshArea.containsMouse ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"
          borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

          Text {
            anchors.centerIn: parent
            text: "󰑐"
            textFormat: Text.PlainText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          MouseArea {
            id: refreshArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.refresh()
          }
        }
      }

      BorderSurface {
        Layout.fillWidth: true
        implicitHeight: Style.space(38)
        radius: Style.cornerRadius
        color: Style.normalFillFor(root.foreground, root.accent)

        RowLayout {
          anchors.fill: parent
          spacing: Style.space(2)

          Repeater {
            model: ["mouse", "trackpad", "trackpoint"]

            delegate: BorderSurface {
              required property string modelData
              Layout.fillWidth: true
              Layout.fillHeight: true
              radius: Style.cornerRadius
              color: root.activeRole === modelData ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"

              Text {
                width: parent.width - Style.space(8)
                anchors.centerIn: parent
                text: root.roleTabLabel(modelData)
                textFormat: Text.PlainText
                color: root.activeRole === modelData ? root.foreground : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: root.activeRole === modelData
                elide: Text.ElideRight
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.activeRole = modelData
              }
            }
          }
        }
      }

      PanelSeparator {
        Layout.fillWidth: true
      }

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        BorderSurface {
          implicitWidth: Style.space(34)
          implicitHeight: Style.space(34)
          radius: Style.cornerRadius
          color: previousArea.containsMouse ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"
          borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

          Text {
            anchors.centerIn: parent
            text: "‹"
            textFormat: Text.PlainText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
          }

          MouseArea {
            id: previousArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.stepDevice(-1)
          }
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(3)

          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: {
              var device = root.selectedDevice()
              return device ? Model.formatDeviceName(device.name) : strings.t("device.notFound")
            }
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideMiddle
          }

          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: {
              var device = root.selectedDevice()
              return !device ? "" : (device.connected ? strings.t("device.connected") : strings.t("device.savedOffline"))
            }
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            horizontalAlignment: Text.AlignHCenter
          }
        }

        BorderSurface {
          implicitWidth: Style.space(34)
          implicitHeight: Style.space(34)
          radius: Style.cornerRadius
          color: nextArea.containsMouse ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"
          borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

          Text {
            anchors.centerIn: parent
            text: "›"
            textFormat: Text.PlainText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
          }

          MouseArea {
            id: nextArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.stepDevice(1)
          }
        }
      }

      PanelSeparator {
        Layout.fillWidth: true
      }

      BorderSurface {
        visible: root.activeRole === "trackpad"
        Layout.fillWidth: true
        implicitHeight: Style.space(52)
        radius: Style.cornerRadius
        opacity: root.selectedDevice() && !root.isSaving ? 1 : 0.55
        color: naturalScrollArea.containsMouse
          ? Style.selectedFillFor(root.foreground, root.accent)
          : Style.normalFillFor(root.foreground, root.accent)
        borderSpec: Border.controlSpec(
          root.selectedDevice() && root.selectedDevice().natural_scroll ? "selected" : "normal",
          root.foreground,
          root.accent
        )

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(8)

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)

            Text {
              text: strings.t("trackpad.naturalScroll.title")
              textFormat: Text.PlainText
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              text: strings.t("trackpad.naturalScroll.description")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Text {
            text: root.selectedDevice() && root.selectedDevice().natural_scroll
              ? strings.t("trackpad.naturalScroll.on")
              : strings.t("trackpad.naturalScroll.off")
            textFormat: Text.PlainText
            color: root.selectedDevice() && root.selectedDevice().natural_scroll ? root.accent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }

        MouseArea {
          id: naturalScrollArea
          anchors.fill: parent
          enabled: !root.isSaving && root.selectedDevice() !== null
          hoverEnabled: true
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: {
            var device = root.selectedDevice()
            if (device) root.applySetting("natural_scroll", !device.natural_scroll)
          }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(6)

        RowLayout {
          Layout.fillWidth: true

          Text {
            text: strings.t("sensitivity.title")
            textFormat: Text.PlainText
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          Item { Layout.fillWidth: true }

          Text {
            text: root.formatSensitivity(root.selectedDevice() ? root.selectedDevice().sensitivity : 0)
            textFormat: Text.PlainText
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Text {
            text: strings.t("sensitivity.slow")
            textFormat: Text.PlainText
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          PanelSlider {
            Layout.fillWidth: true
            bar: root.bar
            enabled: !root.isSaving && root.selectedDevice() !== null
            minimum: -1.0
            maximum: 1.0
            step: 0.05
            value: root.selectedDevice() ? root.selectedDevice().sensitivity : 0
            onReleased: function(value) {
              root.applySetting("sensitivity", Math.round(value * 100) / 100)
            }
          }

          Text {
            text: strings.t("sensitivity.fast")
            textFormat: Text.PlainText
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(6)

        Text {
          text: strings.t("acceleration.title")
          textFormat: Text.PlainText
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Repeater {
            model: ["adaptive", "flat"]

            delegate: BorderSurface {
              required property string modelData
              Layout.fillWidth: true
              implicitHeight: Style.space(68)
              radius: Style.cornerRadius
              color: root.selectedDevice() && root.selectedDevice().accel_profile === modelData
                ? Style.selectedFillFor(root.foreground, root.accent)
                : Style.normalFillFor(root.foreground, root.accent)
              borderSpec: Border.controlSpec(
                root.selectedDevice() && root.selectedDevice().accel_profile === modelData ? "selected" : "normal",
                root.foreground,
                root.accent
              )

              ColumnLayout {
                anchors.centerIn: parent
                spacing: Style.space(3)

                Text {
                  Layout.alignment: Qt.AlignHCenter
                  text: modelData === "flat" ? strings.t("acceleration.flat") : strings.t("acceleration.adaptive")
                  textFormat: Text.PlainText
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Text {
                  Layout.alignment: Qt.AlignHCenter
                  text: modelData === "flat" ? strings.t("acceleration.flatDescription") : strings.t("acceleration.adaptiveDescription")
                  textFormat: Text.PlainText
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.space(9)
                }
              }

              MouseArea {
                anchors.fill: parent
                enabled: !root.isSaving && root.selectedDevice() !== null
                cursorShape: Qt.PointingHandCursor
                onClicked: root.applySetting("accel_profile", modelData)
              }
            }
          }
        }
      }

      Item { Layout.fillHeight: true }

      PanelSeparator {
        Layout.fillWidth: true
      }

      Text {
        Layout.fillWidth: true
        text: root.isSaving ? strings.t("status.saving") : (root.statusNote || strings.t("status.live"))
        textFormat: Text.PlainText
        color: root.isSaving ? root.accent : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideRight
      }
    }
  }
}
