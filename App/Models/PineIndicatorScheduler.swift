import Foundation

/// A chart supplies a fresh snapshot after its native price update.
/// At most one in-flight job and one latest pending snapshot per scheduler.
/// Stale symbol/period/formula results never reach a different chart.
@MainActor
final class PineIndicatorScheduler {
    struct Key: Equatable, Sendable {
        let symbol:String
        let period:Int
        let formulaRevision:String
    }
    private struct Job {
        let key:Key
        let generation:UInt64
        let request:PineRuntimeRequest
        let publish:@MainActor (Result<PinePlotFrame,Error>)->Void
    }
    private let runtime:PineFormulaRuntime
    private var generation:UInt64=0
    private var activeKey:Key?
    private var pending:Job?
    private var inFlight=false
    private var lastLaunch:Date?
    private var wake:Task<Void,Never>?
    private let minimumInterval:TimeInterval
    init(runtime:PineFormulaRuntime = .shared, minimumInterval:TimeInterval=0.5) {
        self.runtime=runtime
        self.minimumInterval=max(0,minimumInterval)
    }
    func submit(key:Key,request:PineRuntimeRequest,publish:@escaping @MainActor (Result<PinePlotFrame,Error>)->Void) {
        if activeKey != key {
            generation &+= 1
            activeKey=key
            lastLaunch=nil
            wake?.cancel();wake=nil
        }
        pending=Job(key:key,generation:generation,request:request,publish:publish)
        pump()
    }
    func invalidate() {
        generation &+= 1
        activeKey=nil
        pending=nil
        lastLaunch=nil
        wake?.cancel();wake=nil
        // The running JS invocation must finish or hit its own budget.
        // Do not start a second invocation or publish stale output.
    }
    private func pump() {
        guard !inFlight,let job=pending else {return}
        let wait=max(0,minimumInterval-(lastLaunch.map{Date().timeIntervalSince($0)} ?? minimumInterval))
        if wait>0 {
            guard wake==nil else{return}
            wake=Task { @MainActor [weak self] in
                do {try await Task.sleep(nanoseconds:UInt64(wait*1_000_000_000))}
                catch {return}
                guard let self else{return}
                self.wake=nil
                self.pump()
            }
            return
        }
        pending=nil
        inFlight=true
        lastLaunch=Date()
        let runtime=self.runtime
        Task { @MainActor [weak self] in
            let output:Result<PinePlotFrame,Error>
            do {output = .success(try await runtime.evaluate(job.request))}
            catch {output = .failure(error)}
            guard let self else{return}
            self.inFlight=false
            if self.activeKey==job.key && self.generation==job.generation {job.publish(output)}
            self.pump()
        }
    }
}
