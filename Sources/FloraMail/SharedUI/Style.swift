import SwiftUI
import FloraCore

enum FloraUI {
    static let sheetPadding: CGFloat = 20
    static let controlRadius: CGFloat = 10
    static let controlShape = RoundedRectangle(cornerRadius: controlRadius, style: .continuous)
    static let panelShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    static let iconTarget: CGFloat = 30
}

extension View {
    func floraControls(_ size: ControlSize = .large) -> some View {
        controlSize(size)
            .buttonBorderShape(.roundedRectangle(radius: FloraUI.controlRadius))
    }

    // Match the unified window toolbar without shrinking the controls in narrow windows.
    func floraBarControls(_ shape: ButtonBorderShape = .capsule) -> some View {
        controlSize(.extraLarge)
            .buttonBorderShape(shape)
    }

    func floraPrimaryAction() -> some View {
        buttonStyle(.borderedProminent)
            .tint(.floraAction)
    }
}

struct FloraSheetHeader: View {
    let title: String
    let systemImage: String
    let doneDisabled: Bool
    let onDone: (() -> Void)?

    init(_ title: String, systemImage: String, doneDisabled: Bool = false, onDone: (() -> Void)? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.doneDisabled = doneDisabled
        self.onDone = onDone
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(Color.floraAccent)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let onDone {
                Spacer(minLength: 0)
                Button("Done", action: onDone)
                    .keyboardShortcut(.cancelAction)
                    .disabled(doneDisabled)
                    .fixedSize()
                    .floraControls()
            }
        }
        .frame(minHeight: FloraUI.iconTarget)
    }
}

extension Color {
    private static let pine = NSColor(srgbRed: 0.055, green: 0.395, blue: 0.345, alpha: 1)
    // The macOS toolbar draws a white glyph over prominent button fills in both appearances.
    static let floraAction = Color(nsColor: pine)
    static let floraAccent = Color(nsColor: NSColor(name: "FloraAccent") { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.65, green: 0.865, blue: 0.77, alpha: 1)
        }
        return pine
    })
    static let floraSurface = Color(nsColor: .textBackgroundColor)
    static let floraTint = Color.floraAccent.opacity(0.08)
}

extension MailCategory {
    var marker: Color {
        switch color {
        case "blue": .blue
        case "indigo": .indigo
        case "green": .green
        case "orange": .orange
        case "teal": .teal
        case "purple": .purple
        default: .floraAccent
        }
    }
}

extension MailMessage {
    var displaySender: String {
        if !from.name.isEmpty { return from.name }
        return from.email.isEmpty ? "Unknown sender" : from.email
    }

    var displaySubject: String { subject.isEmpty ? "No subject" : subject }
}

struct SenderAvatar: View {
    let name: String
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let parts = name.split(whereSeparator: \.isWhitespace)
        let initials = [parts.first?.first, parts.count > 1 ? parts.last?.first : nil]
            .compactMap { $0 }.map { $0.uppercased() }.joined()
        let hues: [Double] = [0.43, 0.57, 0.08, 0.73, 0.36, 0.98]
        let index = name.utf8.reduce(0) { ($0 + Int($1)) % hues.count }
        let color = Color(hue: hues[index], saturation: scheme == .dark ? 0.3 : 0.56,
                          brightness: scheme == .dark ? 0.98 : 0.45)
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.35, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.65)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

struct MessageTime: View {
    let date: Date
    var body: some View {
        Group {
            if Calendar.current.isDateInToday(date) {
                Text(date, style: .time)
            } else if Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) {
                Text(date, format: .dateTime.month(.abbreviated).day())
            } else {
                Text(date, style: .date)
            }
        }.font(.caption).foregroundStyle(.secondary).fixedSize()
            .help(date.formatted(date: .long, time: .shortened))
    }
}

struct EmptyMailView: View {
    var title = "No message selected"
    var message = "Choose a message from the list to read it here."
    var icon = "envelope.open"
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Color.floraAccent)
                .frame(width: 70, height: 70).background(Color.floraTint, in: Circle())
                .padding(.bottom, 4).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(message).foregroundStyle(.secondary).frame(maxWidth: 290)
        }.multilineTextAlignment(.center).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SectionEyebrow: View {
    let title: String
    var body: some View {
        Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(.secondary)
    }
}
