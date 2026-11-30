// swift-tools-version: 5.9
import PackageDescription
let package = Package(name:"CLuaFormula",platforms:[.iOS("18.0"),.macOS(.v13)],
    products:[.library(name:"CLuaFormula",targets:["CLuaFormula"])],
    dependencies:[.package(path:"../CTALib")],
    targets:[.target(name:"CLuaFormula",dependencies:[.product(name:"CTALib",package:"CTALib")],
        path:".",exclude:["README.md"],sources:["qh_lua_formula.c","lua-source"],
        publicHeadersPath:"include",cSettings:[.headerSearchPath("lua-source")])])
