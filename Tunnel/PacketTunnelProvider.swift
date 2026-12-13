import Foundation
import Darwin
import Network
import NetworkExtension
import Libbox

/// 扩展侧日志：只存在扩展进程的内存里（线程安全环形缓冲，最多 600 条 / 128 KB），
/// 主 App 通过 XPC（`sendProviderMessage("log")`）实时拉取。
/// 不再写 App Group 文件：自签证书没有自定义 Group 时写共享容器会失败，
/// 甚至拖住扩展启动（这正是上一版卡在「连接中…」、没有任何 [ext] 日志的原因）。
final class ExtensionLog {
    static let shared = ExtensionLog()

    private let lock = NSLock()
    private var lines: [String] = []
    private var bytes = 0
    private let maxLines = 600
    private let maxBytes = 128 * 1024
    private var lastWriteAt = Date.distantPast
    private var suppressed = 0
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func write(_ message: String, force: Bool = false) {
        shared.add(message, force: force)
    }

    static func text() -> String { shared.snapshot() }

    static func reset() { shared.clear() }

    private func add(_ message: String, force: Bool) {
        let trimmed = message.count > 400 ? String(message.prefix(400)) + "…" : message
        let body = Self.normalized(trimmed)
        lock.lock()
        let now = Date()
        if !force && now.timeIntervalSince(lastWriteAt) < 0.5 {
            suppressed += 1
            lock.unlock()
            return
        }
        let skipped = suppressed
        suppressed = 0
        lastWriteAt = now
        var pending: [String] = []
        if skipped > 0 { pending.append("(省略 \(skipped) 条重复日志)") }
        pending.append(body)
        for text in pending {
            let line = "[" + formatter.string(from: now) + "][ext] " + text
            lines.append(line)
            bytes += line.utf8.count + 1
        }
        while lines.count > maxLines || (bytes > maxBytes && lines.count > 1) {
            let removed = lines.removeFirst()
            bytes -= removed.utf8.count + 1
        }
        if bytes < 0 { bytes = 0 }
        lock.unlock()
        for text in pending { NSLog("UsqueCFTunnel: %@", text) }
    }

    /// 统一成「[ext] 正文」的形式，避免调用方自己带的 [ext] 前缀重复。
    private static func normalized(_ message: String) -> String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("[ext]") {
            text = String(text.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        }
        return text.isEmpty ? "(空日志)" : text
    }

    private func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard !lines.isEmpty else {
            return "（扩展日志为空：扩展可能尚未启动、启动失败，或进程刚被系统回收）"
        }
        return lines.joined(separator: "\n")
    }

    private func clear() {
        lock.lock()
        defer { lock.unlock() }
        lines.removeAll()
        bytes = 0
        suppressed = 0
        lastWriteAt = .distantPast
    }
}

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var service: LibboxBoxService?
    private var platform: TunnelPlatform?

    override func startTunnel(options: [String: NSObject]?) async throws {
        ExtensionLog.reset()
        ExtensionLog.write("[ext] startTunnel begin", force: true)

        guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
              let config = proto.providerConfiguration?["config"] as? String, !config.isEmpty else {
            ExtensionLog.write("[ext] 缺少 sing-box 配置", force: true)
            throw NSError(domain: "UsqueCFTunnel", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "缺少 sing-box 配置"])
        }

        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let work = base.appendingPathComponent("work", isDirectory: true)
        let temp = base.appendingPathComponent("tmp", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
        pruneCaches(base)
        ExtensionLog.write("[ext] 配置 \(config.count) 字节，日志上限 600 条 / 128 KB", force: true)

        let setup = LibboxSetupOptions()
        setup.basePath = base.path
        setup.workingPath = work.path
        setup.tempPath = temp.path
        setup.isTVOS = false
        var setupError: NSError?
        LibboxSetup(setup, &setupError)
        if let setupError {
            ExtensionLog.write("[ext] LibboxSetup 失败: \(setupError.localizedDescription)", force: true)
            throw setupError
        }

        let platform = TunnelPlatform(self)
        self.platform = platform

        var error: NSError?
        let created = LibboxNewService(config, platform, &error)
        if let error {
            ExtensionLog.write("[ext] LibboxNewService 失败: \(error.localizedDescription)", force: true)
            throw error
        }
        guard let created else {
            throw NSError(domain: "UsqueCFTunnel", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "sing-box 服务创建失败"])
        }
        do {
            try created.start()
        } catch {
            ExtensionLog.write("[ext] svc.start 失败: \(error.localizedDescription)", force: true)
            throw error
        }
        service = created
        ExtensionLog.write("[ext] sing-box 已启动", force: true)
    }

    /// 低内存保护：清掉上一轮遗留的临时文件与过旧的缓存条目（不动 work 目录）。
    private func pruneCaches(_ base: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return
        }
        let deadline = Date().addingTimeInterval(-3 * 24 * 3600)
        var removed = 0
        for url in items {
            let name = url.lastPathComponent
            if name == "work" || name == "tmp" { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if modified < deadline {
                if (try? fm.removeItem(at: url)) != nil { removed += 1 }
            }
        }
        if let tmpItems = try? fm.contentsOfDirectory(at: base.appendingPathComponent("tmp"),
                                                      includingPropertiesForKeys: nil) {
            for url in tmpItems {
                if (try? fm.removeItem(at: url)) != nil { removed += 1 }
            }
        }
        if removed > 0 {
            ExtensionLog.write("[ext] 清理 \(removed) 个过期缓存", force: true)
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        let command = String(data: messageData, encoding: .utf8) ?? ""
        // 扩展内存日志：没有 App Group 也能把 [ext] 日志交给主 App。
        if command == "log" {
            completionHandler?(Data(ExtensionLog.text().utf8))
            return
        }
        if command == "ping" {
            let text = service == nil ? "扩展在线，sing-box 未启动" : "扩展在线，sing-box 运行中"
            completionHandler?(Data(text.utf8))
            return
        }
        completionHandler?(Data(ExtensionLog.text().utf8))
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        ExtensionLog.write("[ext] stopTunnel reason=\(reason.rawValue)", force: true)
        try? service?.close()
        service = nil
        platform?.stopMonitor()
        platform = nil
    }
}

/// Libbox 的平台接口实现（TUN 建隧道、物理网卡绑定、默认网卡监听）。
final class TunnelPlatform: NSObject, LibboxPlatformInterfaceProtocol {
    private unowned let tunnel: NEPacketTunnelProvider
    private var monitor: NWPathMonitor?
    private let ifaceLock = NSLock()
    private var lastIfaceName: String = ""
    private var lastIfaceIndex: Int32 = -1
    private var loggedBindFailure = false

    init(_ tunnel: NEPacketTunnelProvider) {
        self.tunnel = tunnel
    }

    func stopMonitor() {
        monitor?.cancel()
        monitor = nil
    }

    func openTun(_ options: LibboxTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        guard let options, let ret0_ else {
            throw NSError(domain: "UsqueCFTunnel", code: 3, userInfo: [NSLocalizedDescriptionKey: "TUN 参数为空"])
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.mtu = NSNumber(value: options.getMTU())

        var dnsServers: [String] = []
        if let dnsServer = try? options.getDNSServerAddress().value, !dnsServer.isEmpty {
            dnsServers = [dnsServer]
            ExtensionLog.write("[ext] DNS servers from Libbox: \(dnsServer)", force: true)
        } else {
            dnsServers = ["172.19.0.2"]
            ExtensionLog.write("[ext] Libbox DNS 地址不可用，回退 172.19.0.2", force: true)
        }
        let dnsSettings = NEDNSSettings(servers: dnsServers)
        dnsSettings.matchDomains = [""]
        dnsSettings.matchDomainsNoSearch = true
        settings.dnsSettings = dnsSettings

        var v4Addresses: [String] = []
        var v4Masks: [String] = []
        if let iterator = options.getInet4Address() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    v4Addresses.append(prefix.address())
                    v4Masks.append(prefix.mask())
                }
            }
        }
        if v4Addresses.isEmpty {
            v4Addresses = ["172.19.0.1"]
            v4Masks = ["255.255.255.252"]
        }
        let v4 = NEIPv4Settings(addresses: v4Addresses, subnetMasks: v4Masks)

        var ipv4Routes: [NEIPv4Route] = []
        if let iterator = options.getInet4RouteAddress() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    ipv4Routes.append(NEIPv4Route(destinationAddress: prefix.address(), subnetMask: prefix.mask()))
                }
            }
        }
        if ipv4Routes.isEmpty { ipv4Routes = [NEIPv4Route.default()] }
        for server in dnsServers { Self.appendHostRoute(server, to: &ipv4Routes) }
        Self.appendHostRoute("172.19.0.2", to: &ipv4Routes)
        v4.includedRoutes = ipv4Routes

        var ipv4Exclude: [NEIPv4Route] = []
        if let iterator = options.getInet4RouteExcludeAddress() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    ipv4Exclude.append(NEIPv4Route(destinationAddress: prefix.address(), subnetMask: prefix.mask()))
                }
            }
        }
        ipv4Exclude.removeAll { $0.destinationAddress == "172.19.0.2" }
        v4.excludedRoutes = ipv4Exclude
        settings.ipv4Settings = v4
        ExtensionLog.write("[ext] IPv4 路由 included=\(ipv4Routes.count) excluded=\(ipv4Exclude.count)", force: true)

        var v6Addresses: [String] = []
        var v6Prefixes: [NSNumber] = []
        if let iterator = options.getInet6Address() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    v6Addresses.append(prefix.address())
                    v6Prefixes.append(NSNumber(value: prefix.prefix()))
                }
            }
        }
        let v6 = NEIPv6Settings(addresses: v6Addresses, networkPrefixLengths: v6Prefixes)
        var ipv6Routes: [NEIPv6Route] = []
        if let iterator = options.getInet6RouteAddress() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    ipv6Routes.append(NEIPv6Route(destinationAddress: prefix.address(),
                                                  networkPrefixLength: NSNumber(value: prefix.prefix())))
                }
            }
        }
        if ipv6Routes.isEmpty { ipv6Routes = [NEIPv6Route.default()] }
        v6.includedRoutes = ipv6Routes
        var ipv6Exclude: [NEIPv6Route] = []
        if let iterator = options.getInet6RouteExcludeAddress() {
            while iterator.hasNext() {
                if let prefix = iterator.next() {
                    ipv6Exclude.append(NEIPv6Route(destinationAddress: prefix.address(),
                                                   networkPrefixLength: NSNumber(value: prefix.prefix())))
                }
            }
        }
        v6.excludedRoutes = ipv6Exclude
        settings.ipv6Settings = v6
        if !v6Addresses.isEmpty {
            ExtensionLog.write("[ext] IPv6 地址 \(v6Addresses.count) 个", force: true)
        }

        let semaphore = DispatchSemaphore(value: 0)
        var setError: Error?
        tunnel.setTunnelNetworkSettings(settings) { error in
            setError = error
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 8) == .timedOut {
            throw NSError(domain: "UsqueCFTunnel", code: 8, userInfo: [NSLocalizedDescriptionKey: "设置网络超时"])
        }
        if let setError { throw setError }
        ExtensionLog.write("[ext] 网络设置已应用", force: true)

        if let fd = tunnel.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32, fd >= 0 {
            ret0_.pointee = fd
            ExtensionLog.write("[ext] tun fd=\(fd)", force: true)
            return
        }
        let fd = LibboxGetTunnelFileDescriptor()
        if fd >= 0 {
            ret0_.pointee = fd
            ExtensionLog.write("[ext] tun fd=\(fd) (libbox)", force: true)
        } else {
            throw NSError(domain: "UsqueCFTunnel", code: 4, userInfo: [NSLocalizedDescriptionKey: "找不到 TUN fd"])
        }
    }

    func usePlatformAutoDetectControl() -> Bool { true }

    /// 直连出站（DoH、节点拨号）绑定到物理网卡，避免被自己的 TUN 再抓一次。
    func autoDetectControl(_ fd: Int32) throws {
        ifaceLock.lock()
        let index = lastIfaceIndex
        ifaceLock.unlock()
        guard index > 0 else { return }
        var value = UInt32(index)
        let length = socklen_t(MemoryLayout.size(ofValue: value))
        let v4 = setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &value, length)
        let v6 = setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF, &value, length)
        if v4 != 0 && v6 != 0 {
            ifaceLock.lock()
            let shouldLog = !loggedBindFailure
            loggedBindFailure = true
            ifaceLock.unlock()
            if shouldLog {
                ExtensionLog.write("[ext] 绑定物理网卡 index=\(index) 失败 errno=\(errno)", force: true)
            }
        }
    }

    private static func appendHostRoute(_ address: String, to routes: inout [NEIPv4Route]) {
        let parts = address.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) else { return }
        if routes.contains(where: { $0.destinationAddress == address }) { return }
        routes.append(NEIPv4Route(destinationAddress: address, subnetMask: "255.255.255.255"))
    }

    func findConnectionOwner(_ ipProtocol: Int32, sourceAddress: String?, sourcePort: Int32,
                             destinationAddress: String?, destinationPort: Int32,
                             ret0_: UnsafeMutablePointer<Int32>?) throws {
        throw NSError(domain: "UsqueCFTunnel", code: 5, userInfo: [NSLocalizedDescriptionKey: "unsupported"])
    }

    func packageName(byUid uid: Int32, error: NSErrorPointer) -> String { "" }

    func uid(byPackageName packageName: String?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        throw NSError(domain: "UsqueCFTunnel", code: 6, userInfo: [NSLocalizedDescriptionKey: "unsupported"])
    }

    func useProcFS() -> Bool { false }

    func writeLog(_ message: String?) {
        ExtensionLog.write(message ?? "")
    }

    func usePlatformDefaultInterfaceMonitor() -> Bool { true }

    func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
        stopMonitor()
        let monitor = NWPathMonitor()
        self.monitor = monitor
        ExtensionLog.write("[ext] 启动默认网卡监听", force: true)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if path.status == .unsatisfied {
                self.ifaceLock.lock()
                self.lastIfaceName = ""
                self.lastIfaceIndex = -1
                self.ifaceLock.unlock()
                listener?.updateDefaultInterface("", interfaceIndex: -1, isExpensive: false, isConstrained: false)
                return
            }
            guard let iface = Self.pickInterface(from: path) else { return }
            let name = iface.name
            let index = Int32(iface.index)
            self.ifaceLock.lock()
            let unchanged = name == self.lastIfaceName && index == self.lastIfaceIndex
            if !unchanged {
                self.lastIfaceName = name
                self.lastIfaceIndex = index
            }
            self.ifaceLock.unlock()
            if unchanged { return }
            ExtensionLog.write("[ext] 默认网卡 \(name) index=\(index)", force: true)
            listener?.updateDefaultInterface(name, interfaceIndex: index,
                                             isExpensive: path.isExpensive, isConstrained: path.isConstrained)
        }
        monitor.start(queue: DispatchQueue(label: "usquecf.tunnel.monitor", qos: .userInitiated))
    }

    private static func pickInterface(from path: Network.NWPath) -> Network.NWInterface? {
        let interfaces = path.availableInterfaces.filter { iface in
            let name = iface.name.lowercased()
            if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return false }
            if iface.type == Network.NWInterface.InterfaceType.loopback { return false }
            return true
        }
        if interfaces.isEmpty { return nil }
        func rank(_ iface: Network.NWInterface) -> Int {
            switch iface.type {
            case .wifi: return 0
            case .cellular: return 1
            case .wiredEthernet: return 2
            default: return 5
            }
        }
        var preferred: [Network.NWInterface] = []
        if path.usesInterfaceType(.wifi) {
            preferred = interfaces.filter { $0.type == .wifi }
        } else if path.usesInterfaceType(.cellular) {
            preferred = interfaces.filter { $0.type == .cellular }
        }
        let pool = preferred.isEmpty ? interfaces : preferred
        return pool.sorted { rank($0) < rank($1) }.first
    }

    func closeDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
        stopMonitor()
    }

    func usePlatformInterfaceGetter() -> Bool { false }

    func getInterfaces() throws -> LibboxNetworkInterfaceIteratorProtocol {
        throw NSError(domain: "UsqueCFTunnel", code: 7, userInfo: [NSLocalizedDescriptionKey: "unsupported"])
    }

    func underNetworkExtension() -> Bool { true }
    func includeAllNetworks() -> Bool { false }
    func clearDNSCache() {}
    func readWIFIState() -> LibboxWIFIState? { nil }
    func send(_ notification: LibboxNotification?) throws {}
}
