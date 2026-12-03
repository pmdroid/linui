#if os(macOS)
    import AppKit
    import LinUICore

    @MainActor
    enum LiveInputProbeReport {
        struct Row: Encodable {
            let time = Date()
            let macOSVersion = ProcessInfo.processInfo.operatingSystemVersionString
            let app: String
            let bundleID: String?
            let pid: Int32
            let windowID: UInt32
            let action: String
            let tier: String
            let condition: String
            let viewPoints: [CGPoint]
            let windowPoints: [CGPoint]
            let globalPoints: [CGPoint]
            let delivery: String
            let result: String
            let cursorMoved: Bool
            let linUIStayedFrontmost: Bool
            let baselineChangedPixelFraction: Double?
            let changedPixelFraction: Double?
            /// The capture's frame path and rates at the trial (PAS-3223).
            let frameStats: LiveFrameStats?
            /// `LiveInputTuning` options on during the trial.
            var tuning = LiveInputTuning.current().names
        }

        static var rows: [Row] = []

        static func data() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(rows)
        }

        static func pixels(_ image: CGImage?) -> [UInt8]? {
            guard let image else { return nil }
            let side = 256
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            let success = pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                guard let context = CGContext(
                    data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            return success ? pixels : nil
        }

        static func diff(_ before: [UInt8]?, _ after: [UInt8]?) -> Double? {
            guard let before, let after, before.count == after.count else { return nil }
            let changed = stride(from: 0, to: before.count, by: 4).count { offset in
                (0 ..< 3).contains { abs(Int(before[offset + $0]) - Int(after[offset + $0])) > 12 }
            }
            return Double(changed) / Double(before.count / 4)
        }
    }
#endif
