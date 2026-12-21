import SwiftUI
import UIKit

struct QihuiSettingsView: View {
    var backgroundStyle = MarketBackgroundStyle()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiInPageStack) private var inPageStack
    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    @AppStorage(QihuiInterfaceStyle.key) private var interfaceStyle = QihuiInterfaceStyle.defaultValue
    let instruments: [FuturesInstrument]
    let favoriteIDs: [String]
    let mainCodes: [String:String]
    private enum SettingsGroup: String { case general, appearance, trade, server }
    @State private var captureRunning = DevicePerformanceCapture.shared.running
    @State private var reportCopied = false
    @State private var marketConfigured = false
    @State private var marketKey = ""
    @State private var marketKeyError = false
    private func groupHeader(_ group: SettingsGroup, _ title: String, icon: String, subtitle: String) -> some View {
        Section {
            NavigationLink {
                groupPage(group, title: title)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 20, weight: .medium))
                        .foregroundStyle(MarketPalette.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline).foregroundStyle(MarketPalette.ink)
                        Text(subtitle).font(.caption).foregroundStyle(MarketPalette.muted)
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 54).contentShape(Rectangle())
            }.listRowBackground(backgroundStyle.formRow)
        }
    }

    var body: some View {
        QihuiPageStack {
            Form {
                groupHeader(.general, "常规设置", icon: "gearshape", subtitle: "涨跌幅基准、版本与诊断")
                groupHeader(.appearance, "外观与配色", icon: "paintpalette", subtitle: "主题、界面风格、K线样式")
                groupHeader(.trade, "交易连接", icon: "wallet.bifold", subtitle: "交易账户与连接配置")
                groupHeader(.server, "服务器配置", icon: "server.rack", subtitle: "行情服务器与访问密钥")
                Section {
                    NavigationLink {
                        MarketInsightView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "chart.bar.xaxis").font(.system(size: 20, weight: .medium))
                                .foregroundStyle(MarketPalette.accent).frame(width: 30)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("市场洞察").font(.headline).foregroundStyle(MarketPalette.ink)
                                Text("自选趋势和板块表现").font(.caption).foregroundStyle(MarketPalette.muted)
                            }
                            Spacer(minLength: 0)
                        }.frame(minHeight: 54).contentShape(Rectangle())
                    }.listRowBackground(backgroundStyle.formRow)
                        .accessibilityIdentifier("settings.market.insight")
                }
            }
            .scrollContentBackground(backgroundStyle.isCustom ? .hidden : .automatic)
            .background(backgroundStyle.isCustom ? backgroundStyle.surface : Color.clear)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                if !inPageStack { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            }
        }.tint(MarketPalette.accent)
    }

    private func groupPage(_ group: SettingsGroup, title: String) -> some View {
        Form {
            if group == .general {
                Section {
                    Text("涨跌幅基准").font(.caption).foregroundStyle(.secondary)
                    Picker("涨跌幅基准", selection: $changeBasis) {
                        Text("昨结").tag("settlement")
                        Text("今开").tag("open")
                    }.pickerStyle(.segmented)
                }.listRowBackground(backgroundStyle.formRow)
                Section("安装版本") {
                    LabeledContent("构建号", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知")
                    LabeledContent("源码提交", value: (Bundle.main.object(forInfoDictionaryKey: "QIHUI_SOURCE_COMMIT") as? String).map { String($0.prefix(12)) } ?? "未知")
                    LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "未知")
                }.listRowBackground(backgroundStyle.formRow)
                Section("性能诊断") {
                    HStack(spacing:0) {
                        Button(captureRunning ? "停止采样" : "开始采样") {
                            if captureRunning { DevicePerformanceCapture.shared.stop() }
                            else { DevicePerformanceCapture.shared.start(); reportCopied = false }
                            captureRunning = DevicePerformanceCapture.shared.running
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(captureRunning ? Color.red : MarketPalette.accent)
                        .frame(maxWidth:.infinity,minHeight:44)
                        Divider().frame(height:24)
                        Button("复制报告") {
                            UIPasteboard.general.string = DevicePerformanceCapture.shared.report()
                            reportCopied = true
                        }.buttonStyle(.borderless).frame(maxWidth:.infinity,minHeight:44)
                            .disabled(captureRunning)
                    }
                    if reportCopied { Text("已复制报告").font(.caption) }
                    Text(captureRunning ? "正在采样，正常使用后返回这里停止并复制。" : "按需采样，数据保存在内存，不上传。")
                        .font(.caption).foregroundStyle(.secondary)
                }.listRowBackground(backgroundStyle.formRow)
                }
                if group == .appearance {
                    Section("界面风格") {
                        Picker("界面风格", selection: $interfaceStyle) {
                            Text("经典版").tag(QihuiInterfaceStyle.classic.rawValue)
                            Text("沉浸版").tag(QihuiInterfaceStyle.immersive.rawValue)
                        }.pickerStyle(.segmented)
                    }.listRowBackground(backgroundStyle.formRow)
                    UnifiedAppearanceFields()
                }
                if group == .trade { TradeConnectionFields().listRowBackground(backgroundStyle.formRow) }
                if group == .server {
                Section {
                    LabeledContent("行情服务器", value: MarketDataService.configuredHost)
                    LabeledContent("行情访问密钥", value: marketConfigured ? "已配置" : "未配置")
                    SecureField("更换行情访问密钥（可选）", text: $marketKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if marketKeyError { Text("密钥格式无效或保存失败").foregroundStyle(.red) }
                    Button("保存行情密钥") {
                        if MarketAccessKey.save(marketKey.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            marketKey = ""; marketKeyError = false; marketConfigured = !MarketAccessKey.load().isEmpty
                        } else { marketKeyError = true }
                    }.disabled(marketKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("行情正常时无需设置。密钥仅保存在本机钥匙串，修改后重新打开期汇。").font(.caption).foregroundStyle(.secondary)
                    if marketConfigured {
                        Button("清除行情密钥", role: .destructive) {
                            if MarketAccessKey.save("") { marketConfigured = false; marketKey = ""; marketKeyError = false }
                            else { marketKeyError = true }
                        }
                    }

                }.listRowBackground(backgroundStyle.formRow)

                }
            }
            .scrollContentBackground(backgroundStyle.isCustom ? .hidden : .automatic)
            .background(backgroundStyle.isCustom ? backgroundStyle.surface : Color.clear)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .onAppear {
                if group == .server { marketConfigured = !MarketAccessKey.load().isEmpty }
                if group == .general { captureRunning = DevicePerformanceCapture.shared.running }
            }
            .onDisappear { if group == .server { marketKey = "" } }
            .tint(MarketPalette.accent)
    }
}
