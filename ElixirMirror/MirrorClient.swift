import CoreMIDI
import CoreGraphics
import Foundation

/// Receives the FM-1 screen mirror (SysEx F0 7D 53 43 ... F7) over CoreMIDI.
final class MirrorClient: ObservableObject {
    @Published var status = "Looking for the FM-1…"
    @Published var image: CGImage?

    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var src = MIDIEndpointRef()
    private var dst = MIDIEndpointRef()

    private let lock = NSLock()
    private var px = [UInt32](repeating: 0xFF00_0000, count: 240 * 240)
    private var dirty = false
    private var win = (x: 0, y: 0, w: 1, h: 0, p: 0)
    private var haveWin = false
    private var sysex = [UInt8]()
    private var inSysex = false
    private var timer: Timer?
    private var keepalive: Timer?

    init() {
        MIDIClientCreateWithBlock("ElixirMirror" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.scan() }
        }
        MIDIInputPortCreate(client, "in" as CFString, { list, ref, _ in
            guard let ref = ref else { return }
            Unmanaged<MirrorClient>.fromOpaque(ref).takeUnretainedValue().read(list)
        }, Unmanaged.passUnretained(self).toOpaque(), &inPort)
        MIDIOutputPortCreate(client, "out" as CFString, &outPort)
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.render() }
        keepalive = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.send(2) }
    }

    func scan() {
        if src != 0 { MIDIPortDisconnectSource(inPort, src) }
        src = 0
        dst = 0
        for i in 0..<MIDIGetNumberOfSources() {
            let s = MIDIGetSource(i)
            var n: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(s, kMIDIPropertyName, &n)
            let name = (n?.takeRetainedValue() as String?) ?? ""
            if name.range(of: "fm-?1|elixir|kettle|m-?vave", options: [.regularExpression, .caseInsensitive]) != nil {
                src = s
                break
            }
        }
        if src != 0 {
            var ent = MIDIEntityRef()
            MIDIEndpointGetEntity(src, &ent)
            if ent != 0, MIDIEntityGetNumberOfDestinations(ent) > 0 {
                dst = MIDIEntityGetDestination(ent, 0)
            }
            MIDIPortConnectSource(inPort, src, nil)
            status = "Connected"
            send(1)
        } else {
            status = "FM-1 not found. Plug it in with USB-C."
        }
    }

    func send(_ c: UInt8) {
        guard dst != 0 else { return }
        var buf = [UInt8](repeating: 0, count: 256)
        let bytes: [UInt8] = [0xF0, 0x7D, 0x53, 0x43, c, 0xF7]
        buf.withUnsafeMutableBytes { raw in
            let list = raw.baseAddress!.assumingMemoryBound(to: MIDIPacketList.self)
            let p = MIDIPacketListInit(list)
            _ = MIDIPacketListAdd(list, raw.count, p, 0, bytes.count, bytes)
            MIDISend(outPort, dst, list)
        }
    }

    private func read(_ list: UnsafePointer<MIDIPacketList>) {
        var p = UnsafeMutablePointer<MIDIPacket>(mutating: UnsafeRawPointer(list).advanced(by: 4).assumingMemoryBound(to: MIDIPacket.self))
        for _ in 0..<list.pointee.numPackets {
            let len = Int(p.pointee.length)
            withUnsafeBytes(of: &p.pointee.data) { raw in
                for b in raw.prefix(len) { feed(b) }
            }
            p = MIDIPacketNext(p)
        }
    }

    private func feed(_ b: UInt8) {
        if b == 0xF0 { sysex = [b]; inSysex = true }
        else if b == 0xF7 {
            if inSysex { sysex.append(b); handle(sysex) }
            inSysex = false
        } else if inSysex && b < 0x80 { sysex.append(b) }
        else if b >= 0x80 { inSysex = false }
    }

    private func unpack7(_ d: [UInt8], _ from: Int, _ to: Int) -> [UInt8] {
        var o = [UInt8]()
        var i = from
        while i < to {
            let k = min(8, to - i), msb = d[i]
            if k > 1 { for j in 1..<k { o.append(d[i + j] | ((msb >> UInt8(j - 1)) & 1) << 7) } }
            i += k
        }
        return o
    }

    private func rgb(_ hi: UInt8, _ lo: UInt8) -> UInt32 {
        let v = UInt32(hi) << 8 | UInt32(lo)
        let r = v >> 11 & 31, g = v >> 5 & 63, b = v & 31
        return 0xFF00_0000 | (b << 3 | b >> 2) << 16 | (g << 2 | g >> 4) << 8 | (r << 3 | r >> 2)
    }

    private func handle(_ d: [UInt8]) {
        guard d.count >= 6, d[1] == 0x7D, d[2] == 0x53, d[3] == 0x43 else { return }
        let r = unpack7(d, 5, d.count - 1)
        lock.lock(); defer { lock.unlock() }
        switch d[4] {
        case UInt8(ascii: "R"):
            for i in px.indices { px[i] = 0xFF00_0000 }
            dirty = true
        case UInt8(ascii: "F"):
            guard r.count >= 6 else { return }
            let x = Int(r[0]), y = Int(r[1]), w = Int(r[2]), h = Int(r[3]), c = rgb(r[4], r[5])
            guard x < 240, y < 240 else { return }
            for j in y..<min(240, y + h) {
                for i in x..<min(240, x + w) { px[j * 240 + i] = c }
            }
            dirty = true
        case UInt8(ascii: "W"):
            guard r.count >= 4 else { return }
            win = (Int(r[0]), Int(r[1]), max(Int(r[2]), 1), Int(r[3]), 0)
            haveWin = true
        case UInt8(ascii: "D"):
            guard haveWin else { return }
            func put(_ c: UInt32) {
                let x = win.x + win.p % win.w, y = win.y + win.p / win.w
                if x < 240 && y < 240 { px[y * 240 + x] = c }
                win.p += 1
            }
            var i = 0
            while i < r.count {
                let c = Int(r[i])
                if c & 128 != 0 {
                    guard i + 2 < r.count else { break }
                    let col = rgb(r[i + 1], r[i + 2])
                    for _ in 0...(c & 127) { put(col) }
                    i += 3
                } else {
                    guard i + 2 * (c + 1) < r.count else { break }
                    for n in 0...c { put(rgb(r[i + 1 + 2 * n], r[i + 2 + 2 * n])) }
                    i += 1 + 2 * (c + 1)
                }
            }
            dirty = true
        default: break
        }
    }

    private func render() {
        lock.lock()
        guard dirty else { lock.unlock(); return }
        dirty = false
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.unlock()
        guard let prov = CGDataProvider(data: data as CFData) else { return }
        image = CGImage(width: 240, height: 240, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 960,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                        provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
