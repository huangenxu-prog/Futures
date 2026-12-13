import Foundation
import XCTest
import CandleKitCore
@testable import NativeBridge

final class NativeStudySelectionTests: XCTestCase {
    func testSharedConfigurationNativeParametersAndFormulaIdentity() throws {
        var settings = ChartDisplaySettings()
        settings.enabled = [.macd, .rsi, .roc, .volume, .adx, .vpvr]
        settings.toolbarKinds = settings.enabled
        settings.macdFast = 8
        settings.macdSlow = 21
        settings.macdSignal = 5
        settings.rsi = 17
        settings.rocPeriod = 9
        settings.vpvrRows = 32
        settings.vpvrWidth = 45
        settings.vpvrValueArea = 65
        settings.vpvrShowPOC = false
        settings.adxDILength = 12
        settings.adxSmoothing = 14
        settings.additionalAverages = [
            AdditionalMovingAverage(type: .ema, period: 20),
            AdditionalMovingAverage(type: .ema, period: 50),
            AdditionalMovingAverage(type: .hma, period: 30)
        ]
        settings.activeAverages = [.ema, .hma]
        settings.toolbarAverages = [.ema, .hma]
        let a = FormulaDefinition(name: "LINE1", source: "//@version=6", enabled: true, pine: true)
        let b = FormulaDefinition(name: "BRT", source: "//@version=6", enabled: true, parameters: "{\"length\":20}", pine: true)
        settings.formulas = [a, b]
        settings.toolbarFormulas = [a.id, b.id]
        let before = settings
        let selection = NativeStudySelection(settings: settings, mode: "dark")
        XCTAssertEqual(settings, before)
        XCTAssertEqual(selection.formulas, [a, b])
        XCTAssertTrue(selection.volumeVisible)
        let profile = try XCTUnwrap(selection.profile)
        XCTAssertEqual(profile.bucketCount, 32)
        XCTAssertEqual(profile.maximumWidthShare, 0.45)
        XCTAssertEqual(profile.valueAreaShare, 0.65)
        XCTAssertFalse(profile.showsPointOfControl)
        let ma = selection.studies.compactMap { $0.indicator as? MovingAverageIndicator }
        XCTAssertEqual(ma.map(\.period), [20, 50])
        let macd = try XCTUnwrap(selection.studies.first { $0.id == "macd" }?.indicator as? MACDIndicator)
        XCTAssertEqual(macd.parameters.integer("fast", default: 0), 8)
        XCTAssertEqual(macd.parameters.integer("slow", default: 0), 21)
        XCTAssertEqual(macd.parameters.integer("signal", default: 0), 5)
        let roc = try XCTUnwrap(selection.studies.first { $0.id == "roc" }?.indicator as? ROCIndicator)
        XCTAssertEqual(roc.parameters.integer("period", default: 0), 9)
        XCTAssertTrue(selection.unsupported.contains("HMA30"))
        XCTAssertTrue(selection.unsupported.contains("ADX independent lengths"))
        XCTAssertFalse(selection.studies.contains { $0.id == "adx" })
        let restored = try JSONDecoder().decode(ChartDisplaySettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored.formulas, [a, b])
        XCTAssertEqual(restored.additionalAverages, settings.additionalAverages)
        print("CANDLEKIT_SHARED_INDICATOR_CONFIGURATION_OK")
    }
}
