import LiveCore
import SwiftUI

/// Shows how full Claude's memory is during a call.
struct ContextMeter: View {
    let use: ContextUse

    var body: some View {
        HStack(spacing: 9) {
            Text(use.outlook).font(.callout.weight(.medium))
            Capsule().fill(.white.opacity(0.25)).frame(width: 70, height: 6)
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: max(6, 70 * use.fraction), height: 6) }
            Text("Memory \(use.percent)% full").font(.callout).monospacedDigit().foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.5), in: Capsule())
        .help("\(use.tokens.formatted()) of \(use.window.formatted()) tokens. The fill is measured; “\(use.outlook)” is an estimate from it.")
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch use.fraction {
        case ..<0.5: Color(red: 0.45, green: 0.78, blue: 0.5)
        case ..<0.75: Color(red: 0.95, green: 0.75, blue: 0.3)
        default: Color(red: 0.95, green: 0.4, blue: 0.33)
        }
    }
}
