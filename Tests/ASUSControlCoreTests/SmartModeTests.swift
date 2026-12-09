import XCTest
@testable import ASUSControlCore

final class SmartModeTests: XCTestCase {
    func testBatteryPowerSelectsEcoSilentWith60HzAndNoGPUBoost() {
        let engine = SmartModePolicyEngine()
        var s = ASUSControlSettings()
        s.smartRefreshPolicy = .ac144Battery60

        let d = engine.evaluate(
            sample: SmartModeSample(onACPower: false, cpuTempCelsius: 58, cpuLoadPercent: 30, activeHeavyAppMatch: "Blender"),
            settings: s
        )
        XCTAssertEqual(d.tier, .batteryEco)
        XCTAssertEqual(d.targetThermalProfile, .silent)
        XCTAssertEqual(d.targetPL1Watts, 25)
        XCTAssertEqual(d.targetPL2Watts, 35)
        XCTAssertFalse(d.targetGPUBoost)
        XCTAssertTrue(d.targetLowPowerMode)
        XCTAssertEqual(d.targetRefreshRateHz, 60)
        XCTAssertTrue(d.targetKeyboardDimOnBattery)
    }

    func testACLightWorkSelectsACQuietWithGPUBoostOff() {
        let engine = SmartModePolicyEngine()
        var s = ASUSControlSettings()
        s.smartRefreshPolicy = .autoAll

        let d = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 55, cpuLoadPercent: 18, frontmostAppName: "Microsoft Edge"),
            settings: s
        )
        XCTAssertEqual(d.tier, .acQuiet)
        XCTAssertEqual(d.targetThermalProfile, .silent)
        XCTAssertEqual(d.targetPL1Watts, 35)
        XCTAssertEqual(d.targetPL2Watts, 45)
        XCTAssertFalse(d.targetGPUBoost)
        XCTAssertFalse(d.targetLowPowerMode)
        XCTAssertEqual(d.targetRefreshRateHz, 60)
    }

    func testACHeavyAppTriggersBoostAndHoldsThroughCooldown() {
        let engine = SmartModePolicyEngine(boostHoldSeconds: 20, requiredHighLoadSamples: 2)
        let s = ASUSControlSettings()
        let t0 = Date(timeIntervalSince1970: 1000)

        let boost = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 62, cpuLoadPercent: 25, frontmostAppName: "Blender", activeHeavyAppMatch: "Blender", now: t0),
            settings: s
        )
        XCTAssertEqual(boost.tier, .acBoost)
        XCTAssertTrue(boost.targetGPUBoost)
        XCTAssertEqual(boost.targetPL1Watts, 65)
        XCTAssertEqual(boost.targetPL2Watts, 85)
        XCTAssertEqual(boost.targetRefreshRateHz, 144)

        // 10s later, back on desktop: still within 20s cooldown hold
        let hold = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 60, cpuLoadPercent: 10, frontmostAppName: "Finder", now: t0.addingTimeInterval(10)),
            settings: s
        )
        XCTAssertEqual(hold.tier, .acBoost)

        // 25s later: cooldown expired -> settles back to acQuiet
        let quiet = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 58, cpuLoadPercent: 10, frontmostAppName: "Finder", now: t0.addingTimeInterval(25)),
            settings: s
        )
        XCTAssertEqual(quiet.tier, .acQuiet)
        XCTAssertFalse(quiet.targetGPUBoost)
    }

    func testSustainedHighCPULoadRequiresConsecutiveSamples() {
        let engine = SmartModePolicyEngine(boostHoldSeconds: 20, requiredHighLoadSamples: 2)
        var s = ASUSControlSettings()
        s.smartCPUBoostThresholdPercent = 45
        let t0 = Date(timeIntervalSince1970: 2000)

        let spike1 = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 60, cpuLoadPercent: 75, now: t0),
            settings: s
        )
        XCTAssertEqual(spike1.tier, .acQuiet)

        let spike2 = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 64, cpuLoadPercent: 70, now: t0.addingTimeInterval(4)),
            settings: s
        )
        XCTAssertEqual(spike2.tier, .acBoost)
        XCTAssertTrue(spike2.targetGPUBoost)
    }

    func testThermalGuardThrottleHysteresis() {
        let engine = SmartModePolicyEngine()
        var s = ASUSControlSettings()
        s.smartThermalThrottleTempC = 82
        s.smartThermalRecoverTempC = 70

        let hot = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 84, cpuLoadPercent: 60, activeHeavyAppMatch: "Blender"),
            settings: s
        )
        XCTAssertEqual(hot.tier, .thermalThrottle)
        XCTAssertLessThanOrEqual(hot.targetPL1Watts, 30)

        // Mid temperature (75C > 70C recover): still throttled
        let cooling = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 75, cpuLoadPercent: 20),
            settings: s
        )
        XCTAssertEqual(cooling.tier, .thermalThrottle)

        // Recovered (69C <= 70C): exits throttle cleanly
        let recovered = engine.evaluate(
            sample: SmartModeSample(onACPower: true, cpuTempCelsius: 69, cpuLoadPercent: 15),
            settings: s
        )
        XCTAssertEqual(recovered.tier, .acQuiet)
    }

    func testLegacySettingsJSONDecodesWithSmartModeDefaults() throws {
        let legacyJSON = """
        {
          "batteryChargeLimitPercent": 80,
          "thermalProfile": "balanced"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ASUSControlSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.batteryChargeLimitPercent, 80)
        XCTAssertEqual(decoded.thermalProfile, .balanced)
        XCTAssertTrue(decoded.smartModeEnabled)
        XCTAssertEqual(decoded.smartRefreshPolicy, .ac144Battery60)
        XCTAssertEqual(decoded.smartACQuietPL1Watts, 35)
    }
}
