import Foundation
import Darwin

/// Apple JavaScriptCore benchmark of the actual production worker classes.
/// Run each configuration in a fresh process. No rendering or network claims.
@main struct LightweightSessionBenchmark {
    static func main() async throws {
        // CI pipes stdout; flush every record, including error diagnostics.
        setbuf(stdout,nil)
        let args=CommandLine.arguments
        guard args.count==6, let count=Int(args[4]), let rounds=Int(args[5]),
              count>=1200,count<=8964,rounds>=2 else {
            throw PineRuntimeFailure(message:"usage: bench assets BRT.pine old|single|dual bars rounds")
        }
        let mode=args[3]
        guard ["old","single","dual"].contains(mode) else {throw PineRuntimeFailure(message:"invalid mode")}
        let assets=URL(fileURLWithPath:args[1])
        let brt=try String(contentsOfFile:args[2],encoding:.utf8)
        let definitions:[LightweightPineWorker.Study]=[
            .init(id:"EMA",source:"//@version=6\nindicator(\"EMA\")\nplot(ta.ema(close,20))",inputJSON:nil,cacheable:true),
            .init(id:"MACD",source:"//@version=6\nindicator(\"MACD\")\n[m,s,h]=ta.macd(close,12,26,9)\nplot(m)\nplot(s)\nplot(h)",inputJSON:nil,cacheable:true),
            .init(id:"ROC",source:"//@version=6\nindicator(\"ROC\")\nplot(ta.roc(close,12))",inputJSON:nil,cacheable:true),
            .init(id:"BRT",source:brt,inputJSON:nil,cacheable:false)
        ]
        let info=PineSymbolInfo(mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:nil,
            timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"SHFE",ticker:"rb",description:"rb")
        var bars=(0..<count).map { i -> PineRuntimeBar in
            let price=100+sin(Double(i)/3)
            let time:Int64=1700000000000+Int64(i)*60000
            return .init(open:price,high:price+2,low:price-2,close:price,volume:Double(i),openTime:time,closeTime:time+60000)
        }
        let old=mode=="old" ? PineFormulaRuntime(assetDirectory:assets):nil
        let single=mode != "old" ? LightweightPineWorker(assetDirectory:assets):nil
        let second=mode=="dual" ? LightweightPineWorker(assetDirectory:assets):nil
        let epoch=UUID()
        var elapsed:[Double]=[],first:[Double]=[]
        var failed=0, attempts=0
        var studyTimes:[String:[Double]]=[:],studyFailures:[String:Int]=[:]
        func ms(_ start:Double)->Double {(ProcessInfo.processInfo.systemUptime-start)*1000}
        func percentile(_ values:[Double],_ p:Double)->Double {
            let ordered=values.sorted()
            return ordered[max(0,min(ordered.count-1,Int(ceil(Double(ordered.count)*p))-1))]
        }
        for revision in 0...rounds {
            if revision>0 {
                let b=bars.removeLast()
                bars.append(.init(open:b.open,high:b.high,low:b.low,close:b.open+Double(revision%19)/10,
                    volume:b.volume+Double(revision),openTime:b.openTime,closeTime:b.closeTime))
            }
            let start=ProcessInfo.processInfo.systemUptime
            let request=PineRuntimeRequest(source:definitions[0].source,symbol:"SHFE:rb",timeframe:"1",bars:bars,symbolInfo:info)
            let market=LightweightPineWorker.Market(request,epoch:epoch,revision:UInt64(revision))
            var firstTime:Double?
            var batchFailures=0
            func record(_ id:String,_ error:String?,_ duration:Double) {
                attempts+=1
                if let error {
                    failed+=1;batchFailures+=1;studyFailures[id,default:0]+=1
                    print("LW_BENCH_STUDY_ERROR mode=\(mode) bars=\(count) revision=\(revision) id=\(id) elapsed_ms=\(duration) error=\(error)")
                } else {
                    if revision>0 {studyTimes[id,default:[]].append(duration)}
                    if firstTime==nil {firstTime=ms(start)}
                    print("LW_BENCH_STUDY_OK mode=\(mode) bars=\(count) revision=\(revision) id=\(id) elapsed_ms=\(duration)")
                }
            }
            if let old {
                for study in definitions {
                    let began=ProcessInfo.processInfo.systemUptime
                    do {
                        let frame=try await old.evaluate(.init(source:study.source,symbol:request.symbol,timeframe:request.timeframe,bars:bars,inputJSON:study.inputJSON,symbolInfo:info))
                        record(study.id,frame.entries.isEmpty ? "empty output":nil,ms(began))
                    } catch {record(study.id,error.localizedDescription,ms(began))}
                }
                // Old adapter waited for the entire batch before publishing.
                if firstTime != nil {firstTime=ms(start)}
            } else if let single {
                if let second {
                    async let slow=second.evaluate(market,studies:[definitions[3]])
                    var completed=Set<String>()
                    do {
                        for try await value in single.stream(market,studies:Array(definitions.prefix(3))) {
                            completed.insert(value.id)
                            record(value.id,value.error ?? (value.frame?.entries.isEmpty != false ? "empty output":nil),ms(start))
                        }
                    } catch {
                        for study in definitions.prefix(3) where !completed.contains(study.id) {record(study.id,error.localizedDescription,ms(start))}
                    }
                    do {
                        let outputs=try await slow
                        if let value=outputs.first {record(value.id,value.error ?? (value.frame?.entries.isEmpty != false ? "empty output":nil),ms(start))}
                        else {record("BRT","missing output",ms(start))}
                    } catch {record("BRT",error.localizedDescription,ms(start))}
                } else {
                    var completed=Set<String>()
                    do {
                        for try await value in single.stream(market,studies:definitions) {
                            completed.insert(value.id)
                            record(value.id,value.error ?? (value.frame?.entries.isEmpty != false ? "empty output":nil),ms(start))
                        }
                    } catch {
                        for study in definitions where !completed.contains(study.id) {record(study.id,error.localizedDescription,ms(start))}
                    }
                }
            }
            let total=ms(start)
            print("LW_BENCH_SAMPLE mode=\(mode) bars=\(count) revision=\(revision) first_ms=\(firstTime.map{String($0)} ?? "none") total_ms=\(total) failures=\(batchFailures)")
            if revision>0 {
                if let firstTime {first.append(firstTime)}
                if batchFailures==0 {elapsed.append(total)}
            }
        }
        func summary(_ values:[Double],_ p:Double)->String {values.isEmpty ? "unavailable":String(percentile(values,p))}
        for study in definitions {
            let samples=studyTimes[study.id] ?? []
            print("LW_BENCH_STUDY_SUMMARY mode=\(mode) bars=\(count) id=\(study.id) success_samples=\(samples.count) failures=\(studyFailures[study.id] ?? 0) p50_ms=\(summary(samples,0.5)) p95_ms=\(summary(samples,0.95))")
        }
        print("LW_BENCH_SUMMARY mode=\(mode) bars=\(count) requested_rounds=\(rounds) valid_full_rounds=\(elapsed.count) attempts=\(attempts) failures=\(failed) first_p50_ms=\(summary(first,0.5)) first_p95_ms=\(summary(first,0.95)) total_p50_ms=\(summary(elapsed,0.5)) total_p95_ms=\(summary(elapsed,0.95))")
        if failed>0 {
            fputs("Benchmark recorded \(failed) study failures; see per-study results\n",stderr)
            exit(EXIT_FAILURE)
        }
    }
}
