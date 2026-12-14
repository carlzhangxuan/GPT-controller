import SwiftUI

final class Feedback {
    private let panel: NSPanel
    private var dismiss: DispatchWorkItem?
    func hide() {
        dismiss?.cancel()
        panel.orderOut(nil)
    }
    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 88),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.sharingType = .none
    }
    func show(_ title: String, detail: String = "", live: Bool = false) {
        dismiss?.cancel()
        let view = HStack(spacing: 14) {
            Image(systemName: live ? "waveform" : "gamecontroller.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(live ? Color.accentColor : .primary)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(3)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13)).opacity(0.86).lineLimit(2).truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary).padding(.horizontal, 18).frame(width: 380, height: 88)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.primary.opacity(0.12)))
        panel.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        {
            let rect = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: rect.midX - 190, y: rect.minY + 48))
        }
        panel.orderFrontRegardless()
        if !live {
            let item = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            dismiss = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: item)
        }
    }
}
