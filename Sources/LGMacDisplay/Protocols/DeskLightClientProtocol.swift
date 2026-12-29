protocol DeskLightClientProtocol: Sendable {
    func discover() async throws -> [DeskTarget]
    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState
}
