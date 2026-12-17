import SwiftUI
import UIKit

struct ReaderView: View {
    @ObservedObject var settings: ReaderSettings
    @StateObject private var vm: ReaderViewModel
    private let onClose: () -> Void

    init(book: Book, settings: ReaderSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        _vm = StateObject(wrappedValue: ReaderViewModel(book: book))
    }

    private func close() {
        if !BookCloser.close() { onClose() }
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = PageGeometry(
                size: CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                             height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom),
                insets: UIEdgeInsets(top: proxy.safeAreaInsets.top, left: proxy.safeAreaInsets.leading,
                                     bottom: proxy.safeAreaInsets.bottom, right: proxy.safeAreaInsets.trailing),
                margin: CGFloat(settings.margin))
            ZStack {
                Color(uiColor: settings.theme.background).ignoresSafeArea()
                if vm.isConfigured {
                    PagedReaderView(vm: vm, style: settings.pageTurn, theme: settings.theme)
                        .id(settings.pageTurn)
                        .ignoresSafeArea()
                        .onAppear {
                            DispatchQueue.main.async { BookTransitionCenter.shared.readerReady = true }
                        }
                }
                ReaderMenu(vm: vm, settings: settings) { close() }
                    .allowsHitTesting(vm.showMenu)
            }
            .animation(.easeOut(duration: 0.22), value: vm.showMenu)
            .onAppear { vm.configure(geometry: geometry, style: settings.layoutStyle) }
            .onChange(of: geometry) { _, newValue in
                vm.configure(geometry: newValue, style: settings.layoutStyle)
            }
            .onChange(of: settings.layoutStyle) { _, newValue in
                vm.configure(geometry: geometry, style: newValue)
            }
        }
        .background {
            ReaderCloseGesture(bookID: vm.book.id, paperColor: settings.theme.background, onClose: onClose)
                .frame(width: 0, height: 0)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $vm.showTOC) {
            TOCView(vm: vm)
        }
        .sheet(isPresented: $vm.showSettings) {
            ReaderSettingsSheet(settings: settings)
                .presentationDetents([.medium, .large])
        }
    }
}

struct ReaderMenu: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var settings: ReaderSettings
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if vm.showMenu {
                topBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { vm.showMenu = false }
            if vm.showMenu {
                bottomPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(\.colorScheme, settings.theme.isDark ? .dark : .light)
    }

    private var topBar: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassPanel(in: Circle(), interactive: true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(vm.book.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(vm.currentChapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button {
                    vm.jump(toChapter: vm.position.chapter - 1)
                } label: {
                    Image(systemName: "backward.end.fill").frame(width: 36, height: 30)
                }
                .disabled(vm.position.chapter == 0)

                VStack(spacing: 2) {
                    Text("\(vm.position.chapter + 1) / \(vm.chapters.count) 章")
                        .font(.footnote.weight(.medium).monospacedDigit())
                    Text(String(format: "全书 %.1f%%", vm.progress(of: vm.position) * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                Button {
                    vm.jump(toChapter: vm.position.chapter + 1)
                } label: {
                    Image(systemName: "forward.end.fill").frame(width: 36, height: 30)
                }
                .disabled(vm.position.chapter >= vm.chapters.count - 1)
            }
            .buttonStyle(.plain)

            HStack {
                menuButton("目录", icon: "list.bullet") {
                    vm.showMenu = false
                    vm.showTOC = true
                }
                menuButton(settings.theme.isDark ? "日间" : "夜间",
                           icon: settings.theme.isDark ? "sun.max" : "moon") {
                    settings.toggleNight()
                }
                menuButton("设置", icon: "textformat.size") {
                    vm.showMenu = false
                    vm.showSettings = true
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .glassPanel(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func menuButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TOCView: View {
    @ObservedObject var vm: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(vm.chapters.indices, id: \.self) { index in
                    Button {
                        vm.jump(toChapter: index)
                        dismiss()
                    } label: {
                        HStack {
                            Text(vm.chapters[index].title)
                                .foregroundStyle(index == vm.position.chapter ? Color.accentColor : Color.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(index)
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(vm.position.chapter, anchor: .center) }
            }
            .navigationTitle("目录 · \(vm.chapters.count) 章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct ReaderSettingsSheet: View {
    @ObservedObject var settings: ReaderSettings

    var body: some View {
        NavigationStack {
            Form {
                Section("文字") {
                    Stepper(value: $settings.fontSize, in: 12...36, step: 1) {
                        LabeledContent("字号", value: "\(Int(settings.fontSize))")
                    }
                    Picker("字体", selection: $settings.fontDesign) {
                        ForEach(ReaderFontDesign.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("排版") {
                    Stepper(value: $settings.lineSpacing, in: 0...30, step: 2) {
                        LabeledContent("行距", value: "\(Int(settings.lineSpacing))")
                    }
                    Stepper(value: $settings.paragraphSpacing, in: 0...40, step: 2) {
                        LabeledContent("段距", value: "\(Int(settings.paragraphSpacing))")
                    }
                    Stepper(value: $settings.margin, in: 8...56, step: 4) {
                        LabeledContent("页边距", value: "\(Int(settings.margin))")
                    }
                }
                Section("背景") {
                    HStack(spacing: 14) {
                        ForEach(ReaderTheme.allCases) { theme in
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(Color(uiColor: theme.background))
                                    .overlay(Text("文").font(.callout).foregroundStyle(Color(uiColor: theme.text)))
                                    .overlay(Circle().stroke(settings.theme == theme ? Color.accentColor : Color.gray.opacity(0.3),
                                                             lineWidth: settings.theme == theme ? 3 : 1))
                                    .frame(width: 42, height: 42)
                                Text(theme.name).font(.caption2).foregroundStyle(.secondary)
                            }
                            .onTapGesture { settings.theme = theme }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Section("翻页") {
                    Picker("翻页方式", selection: $settings.pageTurn) {
                        ForEach(PageTurnStyle.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
