import LiveCore
import SwiftUI

/// Shows the plan's limits during a call, and warns before one can cut it off.
struct LimitsMeter: View {
    /// Nil when the limits couldn't be read.
    let limits: PlanLimits?

    var body: some View {
        HStack(spacing: 9) {
            if let limits {
                if let warning = limits.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").font(.callout.weight(.semibold))
                }
                Text(limits.limits.map { "\($0.name) \($0.percent)%" }.joined(separator: " · ")).font(.callout).monospacedDigit()
                if limits.warning != nil, !limits.tightest.resets.isEmpty { Text("Resets \(limits.tightest.resets)").font(.callout) }
            } else {
                Text("Plan limits unavailable").font(.callout).foregroundStyle(.white.opacity(0.7))
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(limits?.warning == nil ? Color.black.opacity(0.5) : Color(red: 0.68, green: 0.16, blue: 0.13), in: Capsule())
        .help(limits?.limits.map { "\($0.name) limit: \($0.percent)% used, resets \($0.resets)" }.joined(separator: "\n") ?? "Claude Code didn't report your plan's limits.")
        .accessibilityElement(children: .combine)
    }
}
