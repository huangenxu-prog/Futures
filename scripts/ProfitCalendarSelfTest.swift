import Foundation

@main
struct ProfitCalendarSelfTest {
    static func main() throws {
        let fixture = """
        {"year":2026,"basis":"futures_mtm_net_commission_v1","trading_days":[{"date":"2026-12-10","trading":true},{"date":"2026-12-12","trading":false}],"records":[
          {"trading_day":"2026-12-10","net_cents":-5000,"observed_at":10,"settled":true},
          {"trading_day":"2026-12-11","net_cents":30125,"observed_at":20,"settled":false},
          {"trading_day":"2026-12-14","net_cents":0,"observed_at":30,"settled":true}
        ]}
        """
        let response = try JSONDecoder().decode(ProfitCalendarResponse.self, from: Data(fixture.utf8))
        precondition(response.isValid(for: 2026))
        precondition(response.isTradingDay("2026-12-10")==true && response.isTradingDay("2026-12-12")==false)
        precondition(response.isTradingDay("2026-12-11")==nil)
        precondition(!response.isValid(for: 2025))
        let totals = ProfitCalendarTotals(response.records)
        precondition(totals.net == 25125 && totals.profit == 30125 && totals.loss == -5000)
        precondition(totals.wins == 1 && totals.losses == 1 && totals.flat == 1)
        precondition(totals.provisional == 1 && totals.settledCount == 2 && totals.recordedCount == 3)
        precondition(ProfitCalendarTotals.amount(30125) == "+301.25")
        precondition(ProfitCalendarTotals.amount(-5000) == "-50.00")
        precondition(ProfitCalendarTotals([]).recordedCount == 0)
        print("PROFIT_CALENDAR_MODEL_OK")
    }
}
