import StatusBarKit
import SwiftUI

/// Stands in for the host app's theme, which the widget's body needs. The values are arbitrary.
@MainActor
final class TestTheme: ThemeProvider {
    let barHeight: CGFloat = 40
    let barMargin: CGFloat = 0
    let barYOffset: CGFloat = 0
    let barCornerRadius: CGFloat = 0
    let widgetSpacing: CGFloat = 0
    let widgetPaddingH: CGFloat = 0
    let memoryGraphColor = Color.blue
    let cpuGraphColor = Color.blue
    let greenColor = Color.green
    let yellowColor = Color.yellow
    let redColor = Color.red
    let cyanColor = Color.cyan
    let purpleColor = Color.purple
    let accentColor = Color.blue
    let primaryColor = Color.primary
    let secondaryColor = Color.secondary
    let tertiaryColor = Color.gray
    let sfIconFont = Font.body
    let labelFont = Font.body
    let smallFont = Font.body
    let monoFont = Font.body
    let popupLabelFont = Font.body
    let graphWidth: CGFloat = 0
    let graphHeight: CGFloat = 0
    let graphDataPoints = 0
    let barTintHex: UInt32 = 0
    let barTintOpacity = 0.0
    let shadowEnabled = false
    let popupCornerRadius: CGFloat = 0
    let popupPadding: CGFloat = 0
}
