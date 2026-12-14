import AppKit
import ControllerCore
import SwiftUI

/// Controller-only HUD. Never activate Sense Control or disturb the front app's focus.
final class ProfileWheelOverlay {
    private var panel: NSPanel?

    func show(current: ControlSelection, highlighted: ControlSelection?, trigger: PadKey, offKey: PadKey, wheelStick: WheelStick) {
        let view = ProfileWheelView(current: current, highlighted: highlighted, trigger: trigger,
            offKey: offKey, wheelStick: wheelStick)
        if let host = panel?.contentView as? NSHostingView<ProfileWheelView> {
            host.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            let window = NSPanel(
                contentRect: NSRect(origin: .zero, size: host.fittingSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .statusBar
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            window.sharingType = .none
            window.contentView = host
            panel = window
        }
        // Anchor once per hold. Updating the selection must not move or reorder the panel.
        guard let panel, !panel.isVisible else { return }
        let point = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            let rect = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: (rect.midX - panel.frame.width / 2).rounded(),
                y: (rect.midY - panel.frame.height / 2).rounded()))
        }
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}

struct ProfileWheelView: View {
    let current: ControlSelection
    let highlighted: ControlSelection?
    let trigger: PadKey
    let offKey: PadKey
    let wheelStick: WheelStick

    private var hint: String {
        guard let highlighted, highlighted != current else {
            return current == .off
                ? "Release \(trigger.name) to stay off"
                : "Release \(trigger.name) to keep \(current.name)"
        }
        return highlighted == .off
            ? "Release \(trigger.name) to turn profiles off"
            : "Release \(trigger.name) to switch to \(highlighted.name)"
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(Color(nsColor: .windowBackgroundColor))
                Circle().strokeBorder(.primary.opacity(0.15))
                sector(.chatGPT, icon: "bubble.left.and.bubble.right.fill", color: .teal, angle: -90, x: 0, y: -120)
                sector(.googleMeet, icon: "video.fill", color: .blue, angle: 0, x: 120, y: 0)
                sector(.voiceInput, icon: "waveform", color: .purple, angle: 90, x: 0, y: 120)
                sector(.appleMusic, icon: "music.note", color: .pink, angle: 180, x: -120, y: 0)
                VStack(spacing: 5) {
                    if highlighted == .off {
                        Image(systemName: "power").font(.title2.bold()).foregroundStyle(.red)
                        Text("Off")
                    } else {
                        Text(trigger.name).font(.system(size: 13, weight: .bold, design: .rounded))
                            .padding(.horizontal, 8).frame(height: 23)
                            .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                        Text(current == .off ? "Off" : "Profiles")
                    }
                }.font(.headline)
            }.frame(width: 368, height: 368)
            VStack(spacing: 6) {
                Text(hint).font(.headline)
                HStack(spacing: 10) {
                    Label("\(wheelStick.directions) to choose", systemImage: "dpad.fill")
                    Text("·")
                    Text("\(offKey.name)  Off").fontWeight(.semibold)
                }.font(.callout).foregroundStyle(.secondary)
            }
            .frame(width: 368, height: 66)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.15)))
        }
    }

    private func sector(_ profile: ControlSelection, icon: String, color: Color, angle: Double, x: CGFloat, y: CGFloat) -> some View {
        let selected = highlighted == profile
        return ZStack {
            // A quarter turn minus a small gutter at each diagonal.
            Circle().trim(from: 0.004, to: 0.246)
                .stroke(color.gradient, lineWidth: 114)
                .brightness(selected ? -0.32 : 0)
                .opacity(selected ? 1 : 0.12)
                .frame(width: 240, height: 240)
                .rotationEffect(.degrees(angle - 45))
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(selected ? color : Color.secondary.opacity(0.65))
                .offset(x: 49).rotationEffect(.degrees(angle))
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : color)
                    .frame(height: 30)
                    .overlay {
                        if current == profile {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .offset(x: 32, y: -8)
                        }
                    }
                Text(profile.name)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(selected ? Color.white : .primary)
            }.offset(x: x, y: y)
        }
    }
}
