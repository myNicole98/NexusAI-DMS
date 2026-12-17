import QtQuick
import QtQuick.Layouts
import qs.Common

// Settings-section heading: a leading accent bar + the title text.
// The shared visual separator between settings sections — spacing +
// accent treatment, no rules or cards. Single source of truth for the
// settings-section title look; restyle here and every section follows.
RowLayout {
    id: root

    property string title: ""

    spacing: 8

    Rectangle {
        id: bar
        Layout.alignment: Qt.AlignVCenter
        implicitWidth: 3
        implicitHeight: label.implicitHeight
        radius: 1.5
        color: Theme.primary
    }

    Text {
        id: label
        Layout.alignment: Qt.AlignVCenter
        text: root.title
        color: Theme.primary
        font.pixelSize: 13
        font.bold: true
    }
}