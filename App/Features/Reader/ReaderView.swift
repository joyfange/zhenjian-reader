import SwiftUI

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: ReaderSettings
    @StateObject private var vm: ReaderViewModel

    init(book: Book, settings: ReaderSettings) {
        self.settings = settings
        _vm = StateObject(wrappedValue: ReaderViewModel(book: book))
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
                }
                if vm.showMenu {
                    ReaderMenu(vm: vm, settings: settings) { dismiss() }
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: vm.showMenu)
            .onAppear { vm.configure(geometry: geometry, style: settings.layoutStyle) }
            .onChange(of: geometry) { _, newValue in
                vm.configure(geometry: newValue, style: settings.layoutStyle)
            }
            .onChange(of: settings.layoutStyle) { _, newValue in
                vm.configure(geometry: geometry, style: newValue)
            }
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
            HStack(spacing: 4) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.book.title).font(.headline).lineLimit(1)
                    Text(vm.currentChapterTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .background(.ultraThinMaterial)

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { vm.showMenu = false }

            VStack(spacing: 16) {
                HStack {
                    Button("上一章") { vm.jump(toChapter: vm.position.chapter - 1) }
                        .disabled(vm.position.chapter == 0)
                    Spacer()
                    Text(String(format: "%.1f%%", vm.progress(of: vm.position) * 100))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("下一章") { vm.jump(toChapter: vm.position.chapter + 1) }
                        .disabled(vm.position.chapter >= vm.chapters.count - 1)
                }
                HStack {
                    menuButton("目录", icon: "list.bullet") {
                        vm.showMenu = false
                        vm.showTOC = true
                    }
                    menuButton(settings.theme == .night ? "日间" : "夜间",
                               icon: settings.theme == .night ? "sun.max" : "moon") {
                        settings.toggleNight()
                    }
                    menuButton("设置", icon: "textformat.size") {
                        vm.showMenu = false
                        vm.showSettings = true
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(.ultraThinMaterial)
        }
        .environment(\.colorScheme, settings.theme.isDark ? .dark : .light)
    }

    private func menuButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.primary)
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
