import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

@main struct XClipboardApp: App {
    @StateObject private var store = ClipboardStore()
    var body: some Scene {
        MenuBarExtra("X Clipboard", systemImage: "clipboard") {
            ClipboardMenu(store: store)
        }.menuBarExtraStyle(.window)
    }
}

struct ClipboardMenu: View {
    @ObservedObject var store: ClipboardStore
    @State private var draft = ""
    @State private var showSettings = false
    @State private var showPairing = false
    @State private var confirmClear = false
    @State private var copiedID: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("剪贴板").font(.system(size: 20, weight: .bold))
                    HStack(spacing: 5) {
                        Circle().fill(store.online ? Color.green : Color.orange).frame(width: 6, height: 6)
                        Text(store.status).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !store.token.isEmpty {
                    Button { showPairing = true } label: { Image(systemName: "qrcode") }.help("连接其他设备")
                }
                Button { showSettings = true } label: { Image(systemName: "gearshape") }.help("空间设置")
                Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }.help("退出")
            }.buttonStyle(.borderless).padding(16)
            Divider()
            if store.token.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 32)).foregroundStyle(.secondary)
                    Text("连接你的剪贴板").font(.headline)
                    Text("创建空间，然后通过二维码或令牌连接手机。") .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("设置空间") { showSettings = true }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $draft).font(.system(size: 13)).frame(height: 75).scrollContentBackground(.hidden)
                        if draft.isEmpty { Text("输入或粘贴文字…").foregroundStyle(.tertiary).font(.system(size: 13)).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false) }
                    }.padding(5).background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08)))
                    HStack {
                        Button("粘贴并添加", systemImage: "doc.on.clipboard") { store.pasteAndAdd() }
                        Spacer()
                        Button("添加") { let text = draft; store.add(text); if store.error == nil { draft = "" } }.buttonStyle(.borderedProminent).disabled(draft.isEmpty)
                    }.font(.caption)
                }.padding(14)
                HStack {
                    Text("最近内容").font(.system(size: 13, weight: .semibold))
                    Text("\(store.items.count) / 20").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新") { Task { await store.sync() } }.buttonStyle(.plain).foregroundStyle(.secondary)
                    if !store.items.isEmpty { Button("清空") { confirmClear = true }.buttonStyle(.plain).foregroundStyle(.secondary) }
                }.padding(.horizontal, 15).padding(.bottom, 8)
                if store.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.page").font(.title2).foregroundStyle(.tertiary)
                        Text("暂无内容").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(store.items) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.text).font(.system(size: 13)).lineLimit(5).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                                    HStack {
                                        Text(formatted(item.createdAt)).font(.caption2).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("删除") { store.delete(item.id) }.buttonStyle(.plain).foregroundStyle(.secondary)
                                        Button(copiedID == item.id ? "已复制" : "复制") {
                                            store.copy(item.text); copiedID = item.id
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copiedID == item.id { copiedID = nil } }
                                        }.buttonStyle(.bordered)
                                    }.font(.caption)
                                }.padding(11).background(Color(nsColor: .controlBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                        }.padding(.horizontal, 14).padding(.bottom, 12)
                    }
                }
            }
        }
        .frame(width: 390, height: 580)
        .sheet(isPresented: $showSettings) { SettingsView(store: store) }
        .sheet(isPresented: $showPairing) { PairingView(store: store) }
        .alert("清空所有记录？", isPresented: $confirmClear) { Button("清空", role: .destructive) { store.clear() }; Button("取消", role: .cancel) {} } message: { Text("此操作会同步到所有设备。") }
        .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("好", role: .cancel) { store.error = nil } } message: { Text(store.error ?? "") }
    }
    private func formatted(_ value: String) -> String {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return "" }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

struct SettingsView: View {
    @ObservedObject var store: ClipboardStore
    @Environment(\.dismiss) var dismiss
    @State private var enteredToken = ""
    @State private var confirmCreate = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("空间设置").font(.title3.bold()); Spacer(); Button("完成") { do { try store.saveSettings(); dismiss() } catch { store.error = error.localizedDescription } } }
            Text("同步接口").font(.caption.weight(.medium))
            TextField("https://…/clipboard-sync", text: $store.endpoint).textFieldStyle(.roundedBorder)
            Text("网页地址").font(.caption.weight(.medium))
            TextField("https://…", text: $store.webURL).textFieldStyle(.roundedBorder)
            Divider()
            Text("使用已有空间").font(.headline)
            TextField("输入空间令牌", text: $enteredToken).textFieldStyle(.roundedBorder)
            Button("加入空间") { Task { await store.joinSpace(enteredToken); if store.error == nil { dismiss() } } }.disabled(store.working || enteredToken.isEmpty)
            Divider()
            Text("创建新的共享空间").font(.headline)
            Text("新空间为空；旧空间可用原令牌重新加入。") .font(.caption).foregroundStyle(.secondary)
            Button("创建新空间") { confirmCreate = true }.disabled(store.working)
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.red) }
            Spacer()
            Text("令牌是访问和解密空间的凭据，请妥善保管。") .font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 430, height: 440)
        .alert("创建新空间？", isPresented: $confirmCreate) { Button("创建") { Task { await store.createSpace(); if store.error == nil { dismiss() } } }; Button("取消", role: .cancel) {} } message: { Text("请先保存旧空间的令牌，以便日后重新加入。") }
    }
}

struct PairingView: View {
    @ObservedObject var store: ClipboardStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(spacing: 14) {
            HStack { Text("连接其他设备").font(.title3.bold()); Spacer(); Button("完成") { dismiss() } }
            Text("用手机扫描二维码，或在网页输入下方令牌。") .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            if let url = store.pairingURL, let image = qrImage(url.absoluteString) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 190, height: 190).padding(12).background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
            } else { Text("请先设置有效的网页地址。").foregroundStyle(.secondary).frame(height: 214) }
            Text(store.token).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(3).frame(maxWidth: .infinity).padding(10).background(Color(nsColor: .controlBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 8))
            Button("复制令牌") { store.copy(store.token) }
            Text("任何持有令牌的人都能访问此空间。") .font(.caption2).foregroundStyle(.secondary)
        }.padding(22).frame(width: 410)
    }
    private func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
