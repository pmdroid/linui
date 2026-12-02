#if os(macOS)
    import CoreGraphics
    import Darwin
    import LinUICore

    @MainActor
    final class LiveInputSkyLight {
        private typealias Post = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Void
        private typealias SetLocation = @convention(c) (UnsafeMutableRawPointer, CGPoint) -> Void
        private typealias SetField = @convention(c) (UnsafeMutableRawPointer, UInt32, Int64) -> Void
        private typealias ProcessSerial = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
        private typealias FocusRecord = @convention(c) (UnsafeRawPointer, UnsafePointer<UInt8>) -> Int32

        private let postEvent: Post?
        private let setLocation: SetLocation?
        private let setField: SetField?
        private let processSerial: ProcessSerial?
        private let focusRecord: FocusRecord?

        var available: Bool {
            postEvent != nil && setLocation != nil && setField != nil && processSerial != nil &&
                focusRecord !=
                nil
        }

        init() {
            let framework = dlopen(
                "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY
            )
            let global = UnsafeMutableRawPointer(bitPattern: -2)
            postEvent = framework.flatMap { dlsym($0, "SLEventPostToPid") }.map {
                unsafeBitCast($0, to: Post.self)
            }
            setLocation = (framework.flatMap { dlsym($0, "CGEventSetWindowLocation") }
                ?? dlsym(global, "CGEventSetWindowLocation")).map { unsafeBitCast($0, to: SetLocation.self) }
            setField = framework.flatMap { dlsym($0, "SLEventSetIntegerValueField") }.map {
                unsafeBitCast($0, to: SetField.self)
            }
            processSerial = dlsym(global, "GetProcessForPID")
                .map { unsafeBitCast($0, to: ProcessSerial.self) }
            focusRecord = framework.flatMap { dlsym($0, "SLPSPostEventRecordTo") }.map {
                unsafeBitCast($0, to: FocusRecord.self)
            }
        }

        func focus(_ target: LiveInputTarget) -> Bool {
            guard let processSerial, let focusRecord else {
                return false
            }
            var serial: UInt64 = 0
            guard processSerial(target.pid, &serial) == 0 else {
                return false
            }
            // SkyLight's 248-byte focus record, with the window ID in little-endian order.
            var record = [UInt8](repeating: 0, count: 0xF8)
            record[0x04] = 0xF8
            record[0x08] = 0x0D
            record[0x8A] = 0x01
            withUnsafeBytes(of: target.windowID.littleEndian) { bytes in
                record.replaceSubrange(0x3C ..< 0x40, with: bytes)
            }
            return record.withUnsafeBufferPointer { bytes in
                guard let address = bytes.baseAddress else { return false }
                return focusRecord(&serial, address) == 0
            }
        }

        func post(_ event: CGEvent, to target: LiveInputTarget, localPoint: CGPoint, privately: Bool) {
            let raw = Unmanaged.passUnretained(event).toOpaque()
            let windowID = Int64(target.windowID)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowID)
            event.setIntegerValueField(
                .mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                value: windowID
            )
            setLocation?(raw, localPoint)
            if privately {
                if event.type != .scrollWheel {
                    event.setIntegerValueField(.mouseEventSubtype, value: 3)
                }
                // SkyLight accepts routing fields that the public setter treats as read-only.
                setField?(raw, 40, Int64(target.pid))
                setField?(raw, 51, windowID)
                setField?(raw, 91, windowID)
                setField?(raw, 92, windowID)
                postEvent?(target.pid, raw)
            } else {
                event.postToPid(target.pid)
            }
        }
    }
#endif
