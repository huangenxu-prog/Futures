import Foundation

struct FormulaLineColor {
    let red,green,blue,opacity:Double
    init?(hex:String) {
        var h=hex.trimmingCharacters(in:.whitespacesAndNewlines)
        if h.hasPrefix("#"){h.removeFirst()}
        if h.count==3{h=h.map{String(repeating:String($0),count:2)}.joined()}
        if h.count==6{h += "FF"}
        guard h.count==8,let n=UInt32(h,radix:16) else{return nil}
        red=Double((n>>24)&255)/255;green=Double((n>>16)&255)/255
        blue=Double((n>>8)&255)/255;opacity=Double(n&255)/255
    }
    var pineLiteral:String {String(format:"#%02X%02X%02X%02X",Int((red*255).rounded()),Int((green*255).rounded()),Int((blue*255).rounded()),Int((opacity*255).rounded()))}
}
struct FormulaLineStyle {
    var color:FormulaLineColor?
    var width:Double
    var dash:[Double]
}
