import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One-line summary row: title on the left, a live summary and a chevron on
// the right. A disclosure row reveals its contents below, turning the chevron
// down; a navigation row (navigates) only signals activated(). The battery
// and settings views both use it, so every optional group opens the same way.
//
// Being open is not being selected: the row never takes the selected-chip
// fill, only the chevron turns. The text sits `inset` from the row's edge,
// and the hover fill reaches `bleed` past it, so a row whose text is flush
// with the panel's other content still gets a comfortable highlight.
Column {
  id: section
  property QtObject bar: null
  property string title: ""
  property string summary: ""
  property bool expanded: false
  // Rows that only navigate (Settings) show a forward chevron and no body.
  property bool navigates: false
  // A key that also reaches the row, drawn as a small keycap.
  property string shortcut: ""
  property real inset: 0
  property real bleed: 0
  // Off for rows whose owner keeps one of several open at a time: a click
  // then only asks, through toggleRequested(), and the owner sets expanded.
  property bool selfToggle: true
  signal activated()
  signal toggleRequested()
  default property alias contents: body.data
  spacing: 0

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  Item {
    id: header
    objectName: section.objectName + "Header"
    signal clicked()
    width: parent.width
    implicitHeight: Math.max(titleText.implicitHeight, trailing.implicitHeight) + Style.spacing.controlPaddingY * 2
    activeFocusOnTab: true
    readonly property bool hot: rowMouse.containsMouse || activeFocus

    onClicked: {
      if (section.navigates) section.activated()
      else if (section.selfToggle) section.expanded = !section.expanded
      else section.toggleRequested()
    }
    Keys.onReturnPressed: header.clicked()
    Keys.onEnterPressed: header.clicked()
    Keys.onSpacePressed: header.clicked()

    Rectangle {
      x: -section.bleed
      width: parent.width + section.bleed * 2
      height: parent.height
      radius: Style.cornerRadius
      color: header.activeFocus ? Style.focusFillFor(section.foreground, Commons.Color.accent)
        : rowMouse.containsMouse ? Style.hoverFillFor(section.foreground, Commons.Color.accent) : "transparent"
      Behavior on color { ColorAnimation { duration: Style.duration(100) } }
    }

    Text {
      id: titleText
      anchors.left: parent.left
      anchors.leftMargin: section.inset
      anchors.right: trailing.left
      anchors.rightMargin: Style.spacing.controlGap
      anchors.verticalCenter: parent.verticalCenter
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: section.title
      color: section.foreground
      font.family: section.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Row {
      id: trailing
      anchors.right: parent.right
      anchors.rightMargin: section.inset
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.spacing.controlGap

      Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: text !== ""
        width: Math.min(implicitWidth, header.width * 0.55)
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: section.summary
        color: section.foreground
        opacity: 0.6
        font.family: section.fontFamily
        font.pixelSize: Style.font.caption
      }

      Rectangle {
        visible: section.shortcut !== ""
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(height, keyText.implicitWidth + Style.space(8))
        height: keyText.implicitHeight + Style.space(2)
        radius: Math.max(2, Style.cornerRadius)
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(section.foreground.r, section.foreground.g, section.foreground.b, 0.25)

        Text {
          id: keyText
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: section.shortcut
          color: section.foreground
          opacity: 0.6
          font.family: section.fontFamily
          font.pixelSize: Style.font.caption
        }
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(10)
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        // Nerd Font angle-right, turned down while open.
        text: ""
        rotation: section.expanded && !section.navigates ? (LayoutMirroring.enabled ? -90 : 90) : 0
        color: section.foreground
        opacity: header.hot ? 0.9 : 0.5
        font.family: section.fontFamily
        font.pixelSize: Style.font.bodySmall
        Behavior on rotation { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: Style.duration(100) } }
      }
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: header.clicked()
    }
  }

  // Slides open and shut like the stock panel's top-up row, clipping only
  // while it moves so focus rings inside are not trimmed at rest.
  Item {
    id: bodyClip
    readonly property bool shown: section.expanded && !section.navigates
    width: parent.width
    height: shown ? body.implicitHeight : 0
    clip: height < body.implicitHeight
    visible: height > 0
    opacity: shown ? 1 : 0

    Behavior on height {
      NumberAnimation { duration: Style.duration(140); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }
    Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

    Column {
      id: body
      width: parent.width
      spacing: Style.space(10)
      topPadding: Style.space(4)
      bottomPadding: Style.space(12)
    }
  }
}
