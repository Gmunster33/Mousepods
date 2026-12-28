import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A labelled slider: name on the left, current value on the right.
Column {
  id: row
  property QtObject bar: null
  property string label: ""
  property string suffix: "%1"
  property int decimals: 0
  property alias value: slider.value
  property alias minimum: slider.minimum
  property alias maximum: slider.maximum
  property alias step: slider.step
  property alias integer: slider.integer
  signal committed(real value)
  spacing: 0

  Item {
    width: parent.width
    height: name.implicitHeight
    Text {
      id: name
      anchors.left: parent.left
      textFormat: Text.PlainText
      text: row.label
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
    Text {
      anchors.right: parent.right
      textFormat: Text.PlainText
      text: row.suffix.arg(Commons.I18n.formatNumber(slider.liveValue, row.decimals))
      color: Commons.Color.popups.text
      opacity: 0.7
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }
  PanelSlider {
    id: slider
    width: parent.width
    bar: row.bar
    fillColor: Commons.Color.popups.text
    knobColor: Commons.Color.popups.text
    onReleased: function(v) { row.committed(v) }
  }
}
