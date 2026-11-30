#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Generated dependency directory outside App/Vendor tracked baseline.
dest=.native-chart-deps
mkdir -p "$dest"
clone_exact() {
  local url="$1" sha="$2" dir="$3"
  if [ ! -d "$dir/.git" ]; then git clone "$url" "$dir"; fi
  git -C "$dir" fetch origin "$sha"
  git -C "$dir" checkout --detach "$sha"
  test "$(git -C "$dir" rev-parse HEAD)" = "$sha"
}
clone_exact https://github.com/LalanaChami/CandleKit.git 834f5618578757da9095c6ed11bb91e20476cb4e "$dest/CandleKit"
clone_exact https://github.com/hellohublot/native-kline-view.git 3c7688d69ab66a33a77027fcfc6e57c4ce13f176 "$dest/native-upstream"
mkdir -p "$dest/NativeKLineView/Sources/NativeKLineView"
python3 - "$dest" <<'PY'
import pathlib, sys
root=pathlib.Path(sys.argv[1])
src=root/"native-upstream"
out=root/"NativeKLineView"
files=out/"Sources/NativeKLineView"
# Same exclusions as the upstream CocoaPods podspec. No React Native bridge.
exclude={"RNKLineView.swift","HTKLineContainerView.swift"}
for p in sorted((src/"ios/Classes").glob("*.swift")):
    if p.name not in exclude:
        (files/p.name).write_bytes(p.read_bytes())
# The original pod compiles as Swift 4. SPM compiles as modern Swift.
# Update only obsolete spellings and add event forwarding at the native
# scroll/selection boundary. No replacement gesture recognizers.
for p in files.glob("*.swift"):
    text=p.read_text()
    text=text.replace("UIGestureRecognizerState", "UIGestureRecognizer.State").replace("NSAttributedStringKey", "NSAttributedString.Key")
    p.write_text(text)
def replace_exact(path, old, new):
    p=files/path
    text=p.read_text()
    if text.count(old)!=1:
        raise RuntimeError("upstream patch mismatch: "+str(path)+" "+old[:60])
    p.write_text(text.replace(old,new,1))
replace_exact("HTKLineView.swift","    var selectedIndex = -1",'''    var qihuiSelection: ((Double?) -> Void)?
    var qihuiReachedOldest: (() -> Void)?
    var selectedIndex = -1 {
        didSet {
            if oldValue != selectedIndex {
                let time = configManager.modelArray.indices.contains(selectedIndex) ? Double(configManager.modelArray[selectedIndex].id) : nil
                qihuiSelection?(time)
            }
        }
    }''')
replace_exact("HTKLineView.swift","        let contentOffsetX = scrollView.contentOffset.x\n        var visibleStartIndex",'''        guard !configManager.modelArray.isEmpty, configManager.itemWidth > 0 else { return }
        let contentOffsetX = scrollView.contentOffset.x
        if contentOffsetX <= configManager.itemWidth * 2,
           scrollView.isDragging || scrollView.isDecelerating {
            qihuiReachedOldest?()
        }
        var visibleStartIndex''')
# Avoid queue races between live data and native drawing commands. The host
# invokes this API from UIKit's main thread. Preserve the original reload.
replace_exact("NativeKLineContainerView.swift","    public var optionList: String? {",'''    public var qihuiSelection: ((Double?) -> Void)? {
        didSet { klineView.qihuiSelection = qihuiSelection }
    }
    public var qihuiReachedOldest: (() -> Void)? {
        didSet { klineView.qihuiReachedOldest = qihuiReachedOldest }
    }
    @MainActor public func qihuiApply(_ json: String, prepend: Bool = false) {
        guard let data = json.data(using: .utf8),
              let options = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let oldFirst = configManager.modelArray.first?.id
        let oldOffset = klineView.contentOffset.x
        configManager.reloadOptionList(options)
        guard !configManager.modelArray.isEmpty else { return }
        reloadConfigManager(configManager)
        if prepend, let oldFirst,
           let index = configManager.modelArray.firstIndex(where: { $0.id == oldFirst }) {
            klineView.reloadContentOffset(oldOffset + CGFloat(index) * configManager.itemWidth)
        }
    }
    public var optionList: String? {''')
(out/"Package.swift").write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "NativeKLineView",
    platforms: [.iOS(.v13)],
    products: [.library(name: "NativeKLineView", targets: ["NativeKLineView"])],
    dependencies: [.package(url: "https://github.com/airbnb/lottie-ios.git", exact: "4.5.0")],
    targets: [.target(name: "NativeKLineView", dependencies: [.product(name: "Lottie", package: "lottie-ios")])]
)
''')
# Extract upstream example's model/indicator calculation/configuration code,
# not its mock feed, controller, alerts or demo UI. Keep math unchanged.
demo=(src/"examples/ios/Sources/ViewController.swift").read_text()
start=demo.index("    func processKLineData(rawData:")
end=demo.index("private struct KLineItem")
tail=demo[start:end].replace("private extension ViewController", "private extension QihuiNativeDemoCodec")
tail=tail.replace("    func processKLineData(rawData:", "    private func processKLineData(rawData:").replace("    func packOptionList(modelArray:", "    private func packOptionList(modelArray:")
head='''import UIKit
// Adapted from the pinned author example. Native renderer code is untouched.
public final class QihuiNativeDemoCodec {
    private var isDarkTheme = false
    private var selectedTimeType = 2
    private var selectedMainIndicator = 1
    private var selectedSubIndicator = 3
    private var selectedDrawTool = DrawTypeConstants.none
    private var drawShouldContinue = true
    public init() {}
    public func encode(rows: [[Double]], dark: Bool, period: Int, main: Int, sub: Int,
                       digits: Int, colors: [String: Int], scrollToEnd: Bool) -> String? {
        isDarkTheme=dark
        selectedTimeType=period
        selectedMainIndicator=main
        selectedSubIndicator=sub
        let items=rows.compactMap { r -> KLineItem? in
            guard r.count==6, r.allSatisfy({$0.isFinite}) else { return nil }
            return KLineItem(time:r[0],open:r[1],high:r[2],low:r[3],close:r[4],volume:r[5])
        }
        guard items.count==rows.count, !items.isEmpty else { return nil }
        var options=packOptionList(modelArray:processKLineData(rawData:items))
        options["price"]=digits
        options["shouldScrollToEnd"]=scrollToEnd
        options.removeValue(forKey:"drawList")
        if var cfg=options["configList"] as? [String:Any] {
            if let bg=colors["background"] { cfg["backgroundColor"]=bg }
            if let up=colors["up"], let down=colors["down"] {
                cfg["colorList"]=["increaseColor":up,"decreaseColor":down]
            }
            options["configList"]=cfg
        }
        guard JSONSerialization.isValidJSONObject(options),
              let data=try? JSONSerialization.data(withJSONObject:options,options:[.sortedKeys])
        else { return nil }
        return String(data:data,encoding:.utf8)
    }
'''
# The first extracted function is in the class itself; the original extension
# closing brace closes that class. Remaining author helpers stay file-private.
helpers=demo[end:]
(files/"QihuiNativeDemoCodec.swift").write_text(head+tail+helpers)
PY
