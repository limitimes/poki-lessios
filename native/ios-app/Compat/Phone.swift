import Foundation
import PokiCore
import UIKit

/// The developer image is mounted from the computer. Older systems use an already running,
/// loopback-only WebDriverAgent. Neither path needs a relay or exposes an HTTP listener here.
final class Phone: CoreHost, @unchecked Sendable {
    let cancellation = PhoneOperationCancellation()
    var automationCancellation: PhoneOperationCancellation? { cancellation }
    func signingKey() throws -> RelayKey { throw URLError(.unsupportedURL) }
    func accessHashes() -> [String] { [] }
    func runnerState() -> RunnerState { .running }
    func restartRunner() {}

    func jpeg(fromPNG png: Data, width: Int, quality: Double) throws -> Data {
        guard let image = UIImage(data: png), image.size.width > 0 else { throw URLError(.cannotDecodeContentData) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: CGFloat(width), height: CGFloat(width) * image.size.height / image.size.width)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static var usesNative: Bool {
        if #available(iOS 17.4, *) { return true }
        return false
    }

    func connect() async throws -> PokiCore {
        var config = CoreConfig()
        if let own = Bundle.main.bundleIdentifier { config.ownApps.append(own) }
        config.appNames = { false }
        if #available(iOS 17.4, *) {
            let result = await Task.detached {
                InProcessWDA.openThroughGate { PKInProcess.shared().prepare() }
            }.value
            guard result["ok"] as? Bool == true else {
                throw NSError(domain: "LessiOS", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "请确认已开启开发者模式和 UI 自动化，并从电脑挂载开发者镜像。\n\(result["code"] as? String ?? "session_not_ready")"])
            }
            return PokiCore(config: config, host: self, transport: InProcessWDA())
        }
        let transport = URLSessionTransport()
        let reply = try await transport.send(method: "GET", url: config.runnerURL.appendingPathComponent("status"), body: nil, timeout: 3)
        guard reply.status == 200, try JSON.parse(reply.body)["value"]?["ready"]?.bool == true else {
            throw URLError(.cannotConnectToHost)
        }
        return PokiCore(config: config, host: self, transport: transport)
    }

    func close() async {
        if #available(iOS 17.4, *) {
            await Task.detached { _ = PKInProcess.shared().close() }.value
        }
    }
}
