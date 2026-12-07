// Offscreen window adapter only. Native Quickshell PanelWindow needs Wayland;
// all other installed Omarchy UI components remain unchanged in the fixture.
import QtQuick
Item {
  required property Item anchorItem
  required property QtObject bar
  property var owner: null
  property bool open: false
  property Item focusTarget: null
  property int contentWidth: 380
  property int contentHeight: 400
  default property alias contentItem: contentHolder.children
  visible: open
  y: 40
  onOpenChanged: if (open && focusTarget) focusTarget.forceActiveFocus()
  width: contentWidth
  height: contentHeight
  function fittedContentWidth(value) { return Math.min(800, value) }
  // Like the real panel: the cap counts the card's padding and border too,
  // so the content gets the cap less about 2 × popup padding.
  function fittedContentHeight(value, cap) {
    return Math.min(value, cap !== undefined && cap > 0 ? cap - 30 : 700)
  }
  Item { id: contentHolder; anchors.fill: parent }
}
