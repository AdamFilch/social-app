import ButtercupKit
import PushKit

@MainActor
final class PushKitController: NSObject, PKPushRegistryDelegate {
    private let registry = PKPushRegistry(queue: .main)
    private let callKit: CallKitController
    private let devices: DeviceRegistrar

    init(callKit: CallKitController, devices: DeviceRegistrar) {
        self.callKit = callKit
        self.devices = devices
        super.init()
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
    }

    nonisolated func pushRegistry(_: PKPushRegistry, didUpdate credentials: PKPushCredentials, for _: PKPushType) {
        let token = credentials.token.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await devices.set(voip: token) }
    }

    nonisolated func pushRegistry(
        _: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for _: PKPushType,
        completion: @escaping @Sendable () -> Void
    ) {
        let parsed = VoipPayload(payload.dictionaryPayload)
        MainActor.assumeIsolated {
            guard let parsed else {
                callKit.reportUnreadable(completion: completion)
                return
            }
            callKit.reportPush(parsed, completion: completion)
        }
    }
}
