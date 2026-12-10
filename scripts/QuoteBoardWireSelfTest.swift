import Foundation

@main
struct QuoteBoardWireSelfTest {
    static func main() throws {
        typealias Push = MarketDataService.QuoteBoardPush
        typealias Row = MarketDataService.MainContract
        func decode(_ json: String) throws -> Push {
            try JSONDecoder().decode(Push.self, from: Data(json.utf8))
        }
        var board: [String: Row] = [:]
        let initial = try decode(#"{"snapshot":true,"rows":{"CZCE.MA":{"code":"CZCE.MA701","month":"2701","last":2500,"bid":2499},"GFEX.lc":{"code":"GFEX.lc2701","month":"2701","last":85000}},"removed":[]}"#)
        precondition(initial.snapshot)
        initial.apply(to: &board)
        precondition(board.count == 2 && board["CZCE.MA"]?.bid == 2499)
        let delta = try decode(#"{"snapshot":false,"rows":{"CZCE.MA":{"code":"CZCE.MA701","month":"2701","last":2501}},"removed":[]}"#)
        delta.apply(to: &board)
        precondition(board.count == 2 && board["CZCE.MA"]?.last == 2501)
        precondition(board["CZCE.MA"]?.bid == nil && board["GFEX.lc"]?.last == 85000)
        let remove = try decode(#"{"snapshot":false,"rows":{},"removed":["CZCE.MA"]}"#)
        remove.apply(to: &board)
        precondition(board.count == 1 && board["CZCE.MA"] == nil)
        let roll = try decode(#"{"snapshot":false,"rows":{"CZCE.MA":{"code":"CZCE.MA705","month":"2705","last":2600}},"removed":[]}"#)
        roll.apply(to: &board)
        precondition(board.count == 2 && board["CZCE.MA"]?.code == "CZCE.MA705")
        let legacy = try decode(#"{"CZCE.MA":{"code":"CZCE.MA701","month":"2701","last":2510}}"#)
        precondition(legacy.snapshot)
        legacy.apply(to: &board)
        precondition(board.count == 1 && board["CZCE.MA"]?.last == 2510)
        let empty = try decode(#"{"snapshot":true,"rows":{},"removed":[]}"#)
        empty.apply(to: &board)
        precondition(board.isEmpty)
        precondition((try? decode(#"{"snapshot":false,"rows":{}}"#)) == nil)
        print("QUOTE_BOARD_WIRE_OK")
    }
}
