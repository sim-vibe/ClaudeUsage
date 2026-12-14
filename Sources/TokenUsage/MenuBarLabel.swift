import SwiftUI

struct MenuBarLabel: View {
    @EnvironmentObject var model: RateLimitsModel

    private var sessionPct: Int { model.rateLimits?.five_hour?.pct ?? 0 }
    private var weekPct: Int { model.rateLimits?.seven_day?.pct ?? 0 }

    private var labelText: String {
        switch model.menuBarFormat {
        case .both: return "\(sessionPct)% · \(weekPct)%w"
        case .session: return "\(sessionPct)%"
        case .week: return "\(weekPct)%w"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            RobotIcon(frameIndex: model.frameIndex, monochrome: model.useMonochromeIcon)
            if (model.isOnboarded || model.isDemo) && model.rateLimits != nil {
                Text(labelText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
            } else if !model.isOnboarded && !model.isDemo {
                // Before setup: a short call to action.
                Text("Start")
                    .font(.system(size: 11, weight: .medium))
            }
        }
    }
}

struct RobotIcon: View {
    let frameIndex: Int
    var monochrome: Bool = false
    var size: CGFloat = 16

    // Matches the original SwiftBar widget's custom robot frames
    // (~/.claude/widgets/robot_frame_{0-3}.png), embedded as base64.
    // Frame 0 is the grounded pose, so it doubles as the still icon.
    private static let colorFrames: [String] = [
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAl0lEQVR4nGNgGAWUAkZ0gScFHv+J1bzl+CWGjJPPUMxgwTDw0QsK3MfAwITsshNBBmDXdT36xRCy7xZWDehyJ4IM/iP7igmby07deYDTBdjkniDpxfAyCKxxUsNpID45rJEC8zYx4MLTVxiRAvcytQALNlupaqCBtBiYtlh3ASM4kIMElzwjMmeGuRRK+KGHDyH5UTBSAAA0sUB7VXuzRwAAAABJRU5ErkJggg==",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAlUlEQVR4nGNgGOyAEV3gSYHHf2I1bzl+iSHj5DMUM1gwDHz0ggL3MTAwIbvsRJAB2HVdj34xhOy7hVUDutyJIIP/yL5iwuayU3ce4HQBNrknSHoxvAwCa5zUcBqITw5rpMC8TQy48PQVRqTAvUwtwILNVpqAE0EG8FjHxscFmKjtECZqG8iITXCGuRRer6HH7CgYaQAAEHg/h6QoM6QAAAAASUVORK5CYII=",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAg0lEQVR4nGNkQANPCjz+MxAJthy/xJBx8hkjshgLhoGPXjBQApiQXXYiyADsuq5HvxhC9t3CqgFd7kSQwX9kXzFhc9mpOw9wugCb3BMkvRheBoE1Tmo4DcQnBwIoAQoCMG8TAy48fYURKXAvUwuwYLOVJuBEkAE81rHxR8EoGAWDCgAAbdQ7gmTk2zAAAAAASUVORK5CYII=",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAlElEQVR4nGNgGOyAEV3gSYHHf2I1bzl+iSHj5DMUM1gwDHz0ggL3MTAwIbvsRJAB2HVdj34xhOy7hVUDutyJIIP/yL5iwuayU3ce4HQBNrknSHoxvAwCa5zUcBqITw5rpMC8TQy48PQVRqTAvUwtwILNVqqDE0EG8BgnRpymXmaitoGM6AIzzKVQvASLRVzio2AkAgBS8EOHSHzYsAAAAABJRU5ErkJggg==",
    ]

    // Same silhouettes with the eyes punched out to transparent, so template
    // rendering (which keeps only the alpha channel) still shows a face instead
    // of a solid blob. Generated from Art/robot/robot_frame_*.png.
    private static let monoFrames: [String] = [
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAMUlEQVR42mNgGAW0AP9JxPQzEJsifAYQNJimBv6nldcHV6TQ3EBy5fG6jlT5UTAiAAABeW+RMPfXcQAAAABJRU5ErkJggg==",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAANklEQVR42mNgGIrgP4mYfgZiU4TPAIIG09TA/7Ty+uCKFJoZiG4wLj7ZCXxwGki1cBsFwxEAANRQd4maYHKNAAAAAElFTkSuQmCC",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAAMUlEQVR42mNgwAT/ScQEAdUMxKYInwEEDaapgf9p5fXBFSk0MxDdYFz8UTAKRsHgAQCtD2eZupbr2wAAAABJRU5ErkJggg==",
        "iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAYAAACNiR0NAAAANElEQVR42mNgGIrgP4mYfgZiU4TPAIIG09TA/7Ty+uCKFJoZyIBHMUmGDB0DyU53o2CkAADUUHeJV+ucyQAAAABJRU5ErkJggg==",
    ]

    // Decoded once rather than on every animation tick.
    @MainActor private static let colorImages: [NSImage] = decode(colorFrames, template: false)
    @MainActor private static let monoImages: [NSImage] = decode(monoFrames, template: true)

    private static func decode(_ frames: [String], template: Bool) -> [NSImage] {
        frames.compactMap {
            guard let data = Data(base64Encoded: $0), let img = NSImage(data: data) else { return nil }
            img.isTemplate = template
            return img
        }
    }

    var body: some View {
        // Tinting comes from `isTemplate` on the decoded image, so it is not
        // restated here — one switch, set where the frames are built.
        let images = monochrome ? Self.monoImages : Self.colorImages
        if !images.isEmpty {
            Image(nsImage: images[frameIndex % images.count])
                .interpolation(.none)
                .resizable()
                .frame(width: size, height: size)
        }
    }
}
