import Foundation

@main
struct ContractDeliveryWarningSelfTest {
    static func main() {
        let formatter = ISO8601DateFormatter()
        let december = formatter.date(from: "2026-12-24T16:00:00Z")!
        let january = formatter.date(from: "2026-12-31T16:00:00Z")!
        for code in ["DCE.v2612", "DCE.v2701", "CZCE.SA612", "CZCE.SA701", "CZCE.SA2701", "SHFE.rb2701", "GFEX.lc2701", "INE.sc2701"] {
            precondition(ContractDeliveryWarning.isNear(code, now: december), code)
        }
        for code in ["DCE.v2611", "DCE.v2702", "CZCE.SA702", "DCE.v2700", "DCE.v2701-C-100", "CZCE.SA701C100", "DCE.SPC eb2701&v2701", "KQ.m@DCE.v", "DCE.v", "unknown.v2701", "DCE.v701"] {
            precondition(!ContractDeliveryWarning.isNear(code, now: december), code)
        }
        precondition(!ContractDeliveryWarning.isNear(nil, now: december))
        precondition(!ContractDeliveryWarning.isNear("DCE.v2612", now: january))
        precondition(ContractDeliveryWarning.isNear("DCE.v2701", now: january))
        precondition(ContractDeliveryWarning.isNear("CZCE.SA702", now: january))
        precondition(!ContractDeliveryWarning.isNear("DCE.v2703", now: january))
        print("CONTRACT_DELIVERY_WARNING_SELF_TEST_OK")
    }
}
