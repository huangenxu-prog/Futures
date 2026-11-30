import Foundation
@main
struct PaperTradingSelfTest {
    static func main() throws {
        let c = PaperContract(symbol:"CZCE.SR701",name:"白糖",tick:1,multiplier:10,last:5000,bid:4999,ask:5001)
        precondition(c.hasMetadata && c.isConcreteFuture)
        precondition(c.actionTitle(direction:.buy,offset:.open) == "开多")
        precondition(c.actionTitle(direction:.sell,offset:.open) == "开空")
        precondition(c.actionTitle(direction:.sell,offset:.close) == "平多")
        precondition(c.actionTitle(direction:.buy,offset:.close) == "平空")
        let invalid = PaperContract(symbol:"KQ.m@CZCE.SR",name:"主连",tick:1,multiplier:10,last:nil,bid:nil,ask:nil)
        precondition(!invalid.hasMetadata)
        let put = PaperContract(symbol:"CZCE.SR701P5500",name:"白糖",tick:0.5,multiplier:10,last:12,bid:11.5,ask:12,option:PaperOptionDetails(underlying:"CZCE.SR701",side:"PUT",strike:5500))
        precondition(put.hasMetadata && put.isOption)
        precondition(put.actionTitle(direction:.buy,offset:.open) == "买入看跌期权")
        precondition(put.actionTitle(direction:.sell,offset:.close) == "卖出看跌期权")
        let call = PaperContract(symbol:"CZCE.SR701C5500",name:"白糖",tick:0.5,multiplier:10,last:12,bid:11.5,ask:12,option:PaperOptionDetails(underlying:"CZCE.SR701",side:"CALL",strike:5500))
        precondition(call.hasMetadata && call.actionTitle(direction:.buy,offset:.open) == "买入看涨期权")
        let decoded = try JSONDecoder().decode(PaperContract.self,from:JSONEncoder().encode(put))
        precondition(decoded == put)
        print("Cloud trade contract metadata and display labels passed")
    }
}
