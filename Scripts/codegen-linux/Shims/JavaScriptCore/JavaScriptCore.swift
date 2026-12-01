// Minimal stand-in for Apple's Objective-C JavaScriptCore API (JSContext / JSValue),
// implemented on the JavaScriptCore C API shipped by WebKitGTK. It covers only what
// apollo-ios-codegen's GraphQLCompiler uses, so the codegen can run on Linux.
@_exported import CJavaScriptCore
import Foundation

public final class JSVirtualMachine: @unchecked Sendable {
    let group: JSContextGroupRef

    public init() {
        group = JSContextGroupCreate()
    }

    deinit {
        JSContextGroupRelease(group)
    }
}

public final class JSContext: @unchecked Sendable {
    let ref: JSGlobalContextRef
    public let virtualMachine: JSVirtualMachine
    public var exceptionHandler: ((JSContext?, JSValue?) -> Void)?
    public var exception: JSValue?
    /// Apple's JSContext hands out one JSValue wrapper per JavaScript object. Apollo relies on that,
    /// keying caches by ObjectIdentifier(jsValue). Keep wrappers alive for the context's lifetime.
    var objectWrappers: [OpaquePointer: JSValue] = [:]

    public init?(virtualMachine: JSVirtualMachine) {
        self.virtualMachine = virtualMachine
        ref = JSGlobalContextCreateInGroup(virtualMachine.group, nil)
        exceptionHandler = { context, exception in
            context?.exception = exception
        }
    }

    deinit {
        // Values retain the global context themselves, so dropping them first is safe.
        objectWrappers.removeAll()
        exception = nil
        JSGlobalContextRelease(ref)
    }

    public var globalObject: JSValue {
        JSValue.wrap(JSContextGetGlobalObject(ref), in: self)
    }

    @discardableResult
    public func evaluateScript(_ script: String) -> JSValue! {
        let source = JSStringCreateWithUTF8CString(script)
        defer { JSStringRelease(source) }
        var exception: JSValueRef?
        let result = JSEvaluateScript(ref, source, nil, nil, 1, &exception)
        return finish(result, exception)
    }

    func finish(_ result: JSValueRef?, _ exception: JSValueRef?) -> JSValue {
        if let exception {
            exceptionHandler?(self, JSValue.wrap(exception, in: self))
            return JSValue(undefinedIn: self)
        }
        guard let result else {
            return JSValue(undefinedIn: self)
        }
        return JSValue.wrap(result, in: self)
    }

    func makeJS(_ object: Any?) -> JSValueRef {
        switch object {
        case nil:
            return JSValueMakeNull(ref)
        case let value as JSValue:
            return value.ref
        case let value as String:
            let string = JSStringCreateWithUTF8CString(value)
            defer { JSStringRelease(string) }
            return JSValueMakeString(ref, string)
        case let value as Bool:
            return JSValueMakeBoolean(ref, value)
        case let value as Int:
            return JSValueMakeNumber(ref, Double(value))
        case let value as Double:
            return JSValueMakeNumber(ref, value)
        case let value as [Any]:
            let elements: [JSValueRef?] = value.map { makeJS($0) }
            var exception: JSValueRef?
            let array = elements.withUnsafeBufferPointer { buffer in
                JSObjectMakeArray(ref, buffer.count, buffer.baseAddress, &exception)
            }
            return array ?? JSValueMakeUndefined(ref)
        case let value as [String: Any]:
            let object = JSObjectMake(ref, nil, nil)
            for (key, element) in value.sorted(by: { $0.key < $1.key }) {
                let name = JSStringCreateWithUTF8CString(key)
                JSObjectSetProperty(ref, object, name, makeJS(element), 0, nil)
                JSStringRelease(name)
            }
            return object!
        case let .some(value) where Mirror(reflecting: value).displayStyle == .optional:
            // An Optional boxed in Any, such as Apollo's unwrapped optional arguments.
            return makeJS(Mirror(reflecting: value).children.first?.value)
        default:
            preconditionFailure("Unsupported value for JavaScript conversion: \(String(describing: object))")
        }
    }
}

public final class JSValue: Hashable, CustomStringConvertible, @unchecked Sendable {
    let ref: JSValueRef
    // `context` is unowned to avoid a cycle with JSContext.objectWrappers; the raw global context
    // is retained separately so deinit never touches a JSContext that is already being destroyed.
    private let globalContext: JSGlobalContextRef
    public unowned let context: JSContext

    private init(ref: JSValueRef, context: JSContext) {
        self.ref = ref
        self.context = context
        globalContext = JSGlobalContextRetain(context.ref)
        JSValueProtect(globalContext, ref)
    }

    deinit {
        JSValueUnprotect(globalContext, ref)
        JSGlobalContextRelease(globalContext)
    }

    static func wrap(_ ref: JSValueRef, in context: JSContext) -> JSValue {
        guard JSValueIsObject(context.ref, ref) else {
            return JSValue(ref: ref, context: context)
        }
        let key = ref
        if let existing = context.objectWrappers[key] {
            return existing
        }
        let value = JSValue(ref: ref, context: context)
        context.objectWrappers[key] = value
        return value
    }

    convenience init(undefinedIn context: JSContext) {
        self.init(ref: JSValueMakeUndefined(context.ref), context: context)
    }

    public convenience init?(newObjectIn context: JSContext) {
        guard let object = JSObjectMake(context.ref, nil, nil) else {
            return nil
        }
        self.init(ref: object, context: context)
    }

    public convenience init?(object: Any?, in context: JSContext) {
        self.init(ref: context.makeJS(object), context: context)
    }

    private var objectRef: JSObjectRef? {
        guard JSValueIsObject(context.ref, ref) else {
            return nil
        }
        return JSValueToObject(context.ref, ref, nil)
    }

    public var isUndefined: Bool {
        JSValueIsUndefined(context.ref, ref)
    }

    public var isNull: Bool {
        JSValueIsNull(context.ref, ref)
    }

    public var isBoolean: Bool {
        JSValueIsBoolean(context.ref, ref)
    }

    public var isNumber: Bool {
        JSValueIsNumber(context.ref, ref)
    }

    public var isString: Bool {
        JSValueIsString(context.ref, ref)
    }

    public var isObject: Bool {
        JSValueIsObject(context.ref, ref)
    }

    public var isArray: Bool {
        JSValueIsArray(context.ref, ref)
    }

    public func toString() -> String! {
        var exception: JSValueRef?
        guard let string = JSValueToStringCopy(context.ref, ref, &exception) else {
            return nil
        }
        defer { JSStringRelease(string) }
        return Self.swiftString(string)
    }

    public func toBool() -> Bool {
        JSValueToBoolean(context.ref, ref)
    }

    public func toDouble() -> Double {
        JSValueToNumber(context.ref, ref, nil)
    }

    public func toInt32() -> Int32 {
        let number = toDouble()
        guard number.isFinite else {
            return 0
        }
        return Int32(truncatingIfNeeded: Int64(number.rounded(.towardZero)))
    }

    /// Deep conversion, mirroring Apple's `toArray()`: nested objects become dictionaries.
    public func toArray() -> [Any]! {
        guard isArray else {
            return nil
        }
        let length = Int(objectForKeyedSubscript("length").toInt32())
        return (0 ..< length).map { objectForKeyedSubscript($0).toNative() }
    }

    public func toDictionary() -> [AnyHashable: Any]! {
        guard isObject else {
            return nil
        }
        var result: [AnyHashable: Any] = [:]
        for key in ownKeys() {
            result[key] = objectForKeyedSubscript(key).toNative()
        }
        return result
    }

    func toNative() -> Any {
        if isUndefined || isNull {
            return NSNull()
        }
        if isBoolean {
            return toBool()
        }
        if isNumber {
            let number = toDouble()
            if number.rounded() == number, abs(number) < 9.0e15 {
                return Int(number)
            }
            return number
        }
        if isString {
            return toString() as Any
        }
        if isArray {
            return toArray() as Any
        }
        return toDictionary() as Any
    }

    private func ownKeys() -> [String] {
        guard let object = objectRef else {
            return []
        }
        let names = JSObjectCopyPropertyNames(context.ref, object)
        defer { JSPropertyNameArrayRelease(names) }
        let count = JSPropertyNameArrayGetCount(names)
        return (0 ..< count).map { Self.swiftString(JSPropertyNameArrayGetNameAtIndex(names, $0)) }
    }

    public func objectForKeyedSubscript(_ key: Any) -> JSValue! {
        guard let object = objectRef else {
            return JSValue(undefinedIn: context)
        }
        var exception: JSValueRef?
        let result: JSValueRef?
        switch key {
        case let index as Int where index >= 0:
            result = JSObjectGetPropertyAtIndex(context.ref, object, UInt32(index), &exception)
        case let name as String:
            let string = JSStringCreateWithUTF8CString(name)
            defer { JSStringRelease(string) }
            result = JSObjectGetProperty(context.ref, object, string, &exception)
        case let value as JSValue:
            result = JSObjectGetPropertyForKey(context.ref, object, value.ref, &exception)
        default:
            result = JSObjectGetPropertyForKey(context.ref, object, context.makeJS(key), &exception)
        }
        return context.finish(result, exception)
    }

    public func setValue(_ value: Any?, forProperty property: String) {
        guard let object = objectRef else {
            return
        }
        let name = JSStringCreateWithUTF8CString(property)
        defer { JSStringRelease(name) }
        var exception: JSValueRef?
        JSObjectSetProperty(context.ref, object, name, context.makeJS(value), 0, &exception)
        if let exception {
            context.exceptionHandler?(context, JSValue.wrap(exception, in: context))
        }
    }

    public func forProperty(_ property: String) -> JSValue! {
        objectForKeyedSubscript(property)
    }

    public func call(withArguments arguments: [Any]!) -> JSValue! {
        guard let function = objectRef else {
            return JSValue(undefinedIn: context)
        }
        return invoke(function, this: nil, arguments: arguments ?? [])
    }

    public func invokeMethod(_ method: String, withArguments arguments: [Any]!) -> JSValue! {
        guard let this = objectRef, let function = objectForKeyedSubscript(method).objectRef else {
            return JSValue(undefinedIn: context)
        }
        return invoke(function, this: this, arguments: arguments ?? [])
    }

    public func construct(withArguments arguments: [Any]!) -> JSValue! {
        guard let constructor = objectRef else {
            return JSValue(undefinedIn: context)
        }
        let values: [JSValueRef?] = (arguments ?? []).map { context.makeJS($0) }
        var exception: JSValueRef?
        let result = values.withUnsafeBufferPointer { buffer in
            JSObjectCallAsConstructor(context.ref, constructor, buffer.count, buffer.baseAddress, &exception)
        }
        return context.finish(result, exception)
    }

    public func isInstance(of value: Any!) -> Bool {
        guard let constructor = (value as? JSValue)?.objectRef else {
            return false
        }
        return JSValueIsInstanceOfConstructor(context.ref, ref, constructor, nil)
    }

    private func invoke(_ function: JSObjectRef, this: JSObjectRef?, arguments: [Any]) -> JSValue {
        let values: [JSValueRef?] = arguments.map { context.makeJS($0) }
        var exception: JSValueRef?
        let result = values.withUnsafeBufferPointer { buffer in
            JSObjectCallAsFunction(context.ref, function, this, buffer.count, buffer.baseAddress, &exception)
        }
        return context.finish(result, exception)
    }

    public var description: String {
        toString() ?? "undefined"
    }

    public static func == (lhs: JSValue, rhs: JSValue) -> Bool {
        lhs === rhs || JSValueIsStrictEqual(lhs.context.ref, lhs.ref, rhs.ref)
    }

    public func hash(into hasher: inout Hasher) {
        if isObject {
            hasher.combine(ref)
        } else {
            hasher.combine(toString())
        }
    }

    private static func swiftString(_ string: JSStringRef) -> String {
        let size = JSStringGetMaximumUTF8CStringSize(string)
        var buffer = [CChar](repeating: 0, count: size)
        let written = JSStringGetUTF8CString(string, &buffer, size)
        // `written` includes the trailing NUL.
        let bytes = buffer.prefix(max(written - 1, 0)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
