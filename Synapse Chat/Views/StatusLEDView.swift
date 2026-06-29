//
//  StatusLEDView.swift
//  Synapse Chat
//
//  Small colored circle that indicates the agent's online state.
//  - green  → online  (with glow)
//  - yellow → idle
//  - red    → offline / unknown
//

import SwiftUI

/// Enumeration of the three LED states. Decoupled from the shared
/// ChatStatus type so this view can be reused and tested in isolation.
enum StatusLEDState: Hashable {
    case online
    case idle
    case offline
    case unknown
}

struct StatusLEDView: View {

    let state: StatusLEDState
    var size: CGFloat = 10

    private var color: Color {
        switch state {
        case .online:  return Color(red: 0.29, green: 0.87, blue: 0.50) // #4ade80
        case .idle:    return Color(red: 0.98, green: 0.75, blue: 0.14) // #fbbf24
        case .offline: return Color(red: 0.97, green: 0.44, blue: 0.44) // #f87171
        case .unknown: return Color.secondary
        }
    }

    private var glowOpacity: Double {
        state == .online ? 0.6 : 0
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: color.opacity(glowOpacity), radius: state == .online ? 4 : 0)
            .animation(.easeInOut(duration: 0.3), value: state)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isStaticText)
    }

    private var accessibilityText: String {
        switch state {
        case .online:  return NSLocalizedString("status.agent_online", comment: "")
        case .idle:    return NSLocalizedString("status.agent_idle", comment: "")
        case .offline: return NSLocalizedString("status.agent_offline", comment: "")
        case .unknown: return NSLocalizedString("status.agent_unknown", comment: "")
        }
    }

    /// Direct initializer with explicit state.
    init(state: StatusLEDState, size: CGFloat = 10) {
        self.state = state
        self.size = size
    }

    /// Convenience initializer that derives the LED state from a shared
    /// ChatStatus value (whose `status` field is one of "online" / "idle" /
    /// "offline").
    ///
    /// The raw `status.status` string is trimmed of surrounding whitespace
    /// before the switch — this is defensive hardening against backend
    /// drift (e.g. a future server revision that accidentally serialises
    /// `" online "` with padding). Without the trim, `" online "` would
    /// fall through to `.unknown`, showing a grey LED for an agent who is
    /// actually online. The case-insensitivity (`.lowercased()`) is
    /// preserved from before.
    init(status: ChatStatus?, size: CGFloat = 10) {
        self.size = size
        guard let status = status else {
            self.state = .unknown
            return
        }
        switch status.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "online":  self.state = .online
        case "idle":    self.state = .idle
        case "offline": self.state = .offline
        default:        self.state = .unknown
        }
    }
}

// MARK: - Previews

#if DEBUG
struct StatusLEDView_Previews: PreviewProvider {
    static var previews: some View {
        HStack(spacing: 16) {
            StatusLEDView(state: .online, size: 14)
            StatusLEDView(state: .idle, size: 14)
            StatusLEDView(state: .offline, size: 14)
            StatusLEDView(state: .unknown, size: 14)
        }
        .padding()
        .background(Color.appBackground)
        .previewLayout(.sizeThatFits)
    }
}
#endif
