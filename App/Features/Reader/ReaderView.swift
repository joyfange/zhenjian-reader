import SwiftUI
import UIKit

struct ReaderView: View {
    @ObservedObject var settings: ReaderSettings
    @StateObject private var vm: ReaderViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var originalBrightness: CGFloat?
    private let onClose: () -> Void

    init(book: Book, settings: ReaderSettings, onClose: @escaping () -> Void) {
        self.settings = settings
        self.onClose = onClose
        _vm = StateObject(wrappedValue: ReaderViewModel(book: book))
    }

    private var systemDark: Bool { colorScheme == .dark }
    private var palette: ReaderPalette { settings.effectivePalette(systemDark: systemDark) }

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
                margin: CGFloat(settings.margin),
                verticalMargin: CGFloat(settings.verticalMargin),
                showHeader: settings.showHeader,
                showFooter: settings.showFooter)
            let style = settings.layoutStyle(systemDark: systemDark)
            ZStack {
                Color(uiColor: palette.backgroundColor).ignoresSafeArea()
                if vm.isConfigured {
                    PagedReaderView(vm: vm, style: settings.pageTurn)
                        .id(settings.pageTurn)
                        .ignoresSafeArea()
                        .onAppear {
                            DispatchQueue.main.async { BookTransitionCenter.shared.readerReady = true }
                        }
                }
                ReaderMenu(vm: vm, settings: settings, systemDark: systemDark) { close() }
                    .allowsHitTesting(vm.showMenu)
            }
            .animation(.easeOut(duration: 0.22), value: vm.showMenu)
            .onAppear { vm.configure(geometry: geometry, style: style) }
            .onChange(of: geometry) { _, newValue in
                vm.configure(geometry: newValue, style: style)
            }
            .onChange(of: style) { _, newValue in
                vm.configure(geometry: geometry, style: newValue)
            }
        }
        .background {
            ReaderCloseGesture(bookID: vm.book.id, paperColor: palette.backgroundColor, onClose: onClose)
                .frame(width: 0, height: 0)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { applyScreenSettings() }
        .onDisappear { restoreScreenSettings() }
        .onChange(of: settings.keepScreenOn) { _, _ in applyScreenSettings() }
        .onChange(of: settings.useSystemBrightness) { _, _ in applyScreenSettings() }
        .onChange(of: settings.brightness) { _, _ in applyScreenSettings() }
        .sheet(isPresented: $vm.showTOC) {
            TOCView(vm: vm)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
        .sheet(isPresented: $vm.showSettings) {
            ReaderSettingsSheet(settings: settings, isEPUB: vm.book.format == "epub", systemDark: systemDark)
                .presentationDetents([.medium, .large])
                .glassSheetBackground()
        }
    }

    private var screen: UIScreen? { BookOpener.keyWindow()?.windowScene?.screen }

    private func applyScreenSettings() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
        guard let screen else { return }
        if settings.useSystemBrightness {
            if let original = originalBrightness {
                screen.brightness = original
                originalBrightness = nil
            }
        } else {
            if originalBrightness == nil { originalBrightness = screen.brightness }
            screen.brightness = CGFloat(min(max(settings.brightness, 0.02), 1))
        }
    }

    private func restoreScreenSettings() {
        UIApplication.shared.isIdleTimerDisabled = false
        if let original = originalBrightness {
            screen?.brightness = original
            originalBrightness = nil
        }
    }
}

// MARK: - 菜单

struct ReaderMenu: View {
    @ObservedObject var vm: ReaderViewModel
    @ObservedObject var settings: ReaderSettings
    let systemDark: Bool
    var onClose: () -> Void

    private var isDark: Bool { settings.effectivePalette(systemDark: systemDark).isDark }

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
        .environment(\.colorScheme, isDark ? .dark : .light)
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

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { settings.brightness },
            set: { value in
                settings.useSystemBrightness = false
                settings.brightness = value
            })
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

            HStack(spacing: 10) {
                Image(systemName: "sun.min").font(.footnote).foregroundStyle(.secondary)
                Slider(value: brightnessBinding, in: 0.02...1)
                    .opacity(settings.useSystemBrightness ? 0.45 : 1)
                Image(systemName: "sun.max").font(.footnote).foregroundStyle(.secondary)
                Button {
                    settings.useSystemBrightness.toggle()
                } label: {
                    Text("系统")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(settings.useSystemBrightness ? Color.white : Color.primary)
                        .background(settings.useSystemBrightness ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack {
                menuButton("目录", icon: "list.bullet") {
                    vm.showMenu = false
                    vm.showTOC = true
                }
                menuButton(isDark ? "日间" : "夜间", icon: isDark ? "sun.max" : "moon") {
                    settings.toggleNight(systemDark: systemDark)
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

// MARK: - 目录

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
                    .listRowBackground(Color.clear)
                    .id(index)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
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
