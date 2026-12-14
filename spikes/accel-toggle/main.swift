// Phase 0 spike: set pointer acceleration live. Throwaway. Never imported by the app.
//
// Finding so far (docs/decisions.md): the System Settings switch changes two things,
// the pref key `com.apple.mouse.linear` and the live HID value
// `HIDUseLinearScalingMouseAcceleration` (1 = acceleration off).
// Writing the key alone does nothing live. `hidutil --set` on the device service didn't either.
//
// This spike tries the two HID write paths and reads back what each one changes:
//   --read                 print the value as the event system and each mouse service see it
//   --system <0|1>         IOHIDEventSystemClientSetProperty: set it on the whole event system
//   --service <0|1>        IOHIDServiceClientSetProperty: set it on each mouse service
//   --type <n>             (add to any mode) event-system client type, see below
//   --legacy-read          IOHIDGetParameter via NXOpenEventStatus (what the System Settings pane reads)
//   --legacy <0|1>         IOHIDSetParameter via NXOpenEventStatus (public, deprecated API the pane uses)
// It never writes the pref key; the test does that separately so we can see each effect alone.
//
// Build: swiftc -O main.swift -o accel-toggle

import Foundation
import IOKit.hid

let key = "HIDUseLinearScalingMouseAcceleration" as CFString

// IOHIDEventSystemClientCreateWithType is not in the public headers (SPI), so we declare it.
// Types per IOKit's open source: 0 admin, 1 monitor, 2 passive, 3 rate-controlled, 4 simple.
// The public CreateSimpleClient gives type 4, which the event system treats as read-only.
@_silgen_name("IOHIDEventSystemClientCreateWithType")
func IOHIDEventSystemClientCreateWithType(_ allocator: CFAllocator?, _ type: Int32,
                                          _ attributes: CFDictionary?) -> IOHIDEventSystemClient?

// --type <n> picks the client type (default: simple, the public API).
let clientType: Int32 = {
    if let i = CommandLine.arguments.firstIndex(of: "--type"), i + 1 < CommandLine.arguments.count,
       let n = Int32(CommandLine.arguments[i + 1]) { return n }
    return 4
}()
let client: IOHIDEventSystemClient = clientType == 4
    ? IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    : (IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, clientType, nil)
       ?? { print("could not create client type \(clientType)"); exit(3) }())
print("client type \(clientType)")

/// Mouse services (Generic Desktop / Mouse): the Keychron, plus pointer services like the trackpad.
func mouseServices() -> [IOHIDServiceClient] {
    let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
    return services.filter {
        IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)) != 0
    }
}

func name(_ s: IOHIDServiceClient) -> String {
    IOHIDServiceClientCopyProperty(s, kIOHIDProductKey as CFString) as? String ?? "?"
}

func read() {
    let sys = IOHIDEventSystemClientCopyProperty(client, key)
    print("event system: \(sys.map { "\($0)" } ?? "nil")")
    for s in mouseServices() {
        let v = IOHIDServiceClientCopyProperty(s, key)
        print("service \(name(s)): \(v.map { "\($0)" } ?? "nil")")
    }
}

let args = CommandLine.arguments
func valueArg() -> NSNumber {
    guard args.count >= 3, let n = Int(args[2]), n == 0 || n == 1 else {
        print("value must be 0 or 1"); exit(2)
    }
    return NSNumber(value: n)
}

// Legacy IOHIDSystem parameter API. Public but deprecated. MouseExtension imports exactly these
// (IOHIDGetParameter/IOHIDSetParameter), and IOHIDSystem keeps its own "HIDParameters" copy,
// which is what the switch reflects.
func legacyGet() -> Int32? {
    let handle = NXOpenEventStatus()
    defer { NXCloseEventStatus(handle) }
    var value: Int32 = -1
    var actual: IOByteCount = 0
    let kr = IOHIDGetParameter(handle, key, IOByteCount(MemoryLayout<Int32>.size), &value, &actual)
    return kr == KERN_SUCCESS ? value : nil
}

func legacySet(_ v: Int32) -> kern_return_t {
    let handle = NXOpenEventStatus()
    defer { NXCloseEventStatus(handle) }
    var value = v
    return IOHIDSetParameter(handle, key, &value, IOByteCount(MemoryLayout<Int32>.size))
}

switch args.dropFirst().first {
case "--legacy-read":
    print("legacy parameter: \(legacyGet().map(String.init) ?? "read failed")")
case "--legacy":
    print("IOHIDSetParameter -> \(legacySet(valueArg().int32Value) == KERN_SUCCESS ? "success" : "failed")")
    print("legacy parameter: \(legacyGet().map(String.init) ?? "read failed")")
    read()
case "--read":
    read()
case "--system":
    let ok = IOHIDEventSystemClientSetProperty(client, key, valueArg())
    print("IOHIDEventSystemClientSetProperty -> \(ok)")
    read()
case "--service":
    let v = valueArg()
    for s in mouseServices() {
        print("IOHIDServiceClientSetProperty \(name(s)) -> \(IOHIDServiceClientSetProperty(s, key, v))")
    }
    read()
default:
    print("usage: accel-toggle --read | --system <0|1> | --service <0|1>")
}
