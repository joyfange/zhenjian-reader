import SwiftUI
import SwiftData

// 书架的筛选面板、标签多选、分组与标签管理（v0.62.0）

/// 筛选面板：分组单选、标签多选（同时满足），新建分组 / 标签，进入管理
struct ShelfFilterPanel: View {
    @Binding var groupRaw: String
    @Binding var tagsRaw: String
    /// 书架现在在「私密」页签（v0.63.1：计数跟着页签走）
    var secretTab = false
    @ObservedObject private var store = ShelfStore.shared
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 计数和书架上这个页签里的书一致（v0.63.1）：私密书架开着时，「私密」页签只数私密书，其他页签不数私密书
    /// （v0.63.0 解锁后把私密书也算进了普通页签的分组、标签计数，和书架上看到的对不上）
    private var books: [Book] {
        guard privacy.enabled else { return allBooks }
        let ids = store.privateIDs
        guard !ids.isEmpty else { return secretTab ? [] : allBooks }
        return allBooks.filter { ids.contains($0.id) == secretTab }
    }
    @Environment(\.dismiss) private var dismiss
    @State private var addingGroup = false
    @State private var addingTag = false
    @State private var draft = ""

    private var selectedGroup: UUID? {
        guard let id = UUID(uuidString: groupRaw), store.groups.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private var selectedTags: Set<UUID> {
        Set(tagsRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }).filter { id in store.tags.contains { $0.id == id } }
    }

    private func setTags(_ ids: Set<UUID>) {
        tagsRaw = ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    private func groupCount(_ id: UUID) -> Int {
        books.filter { store.group(of: $0.id) == id }.count
    }

    private func tagCount(_ id: UUID) -> Int {
        books.filter { store.tagIDs(of: $0.id).contains(id) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("全部分组", icon: "tray.2", count: nil, selected: selectedGroup == nil, multi: false) { groupRaw = "" }
                    ForEach(store.groups) { group in
                        row(group.name, icon: "folder", count: groupCount(group.id), selected: selectedGroup == group.id, multi: false) {
                            groupRaw = selectedGroup == group.id ? "" : group.id.uuidString
                        }
                    }
                    Button {
                        draft = ""
                        addingGroup = true
                    } label: {
                        Label("新建分组", systemImage: "folder.badge.plus")
                    }
                } header: {
                    HStack {
                        Text("分组（单选）")
                        Spacer()
                        NavigationLink { ShelfGroupsList(closable: false) } label: { Text("管理") }
                            .font(.themed(.footnote))
                            .textCase(nil)
                    }
                }
                .glassListRow()

                Section {
                    if store.tags.isEmpty {
                        Text("还没有标签。长按书或在批量选择里给书打标签，一本书可以有多个标签。")
                            .font(.themed(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.tags) { tag in
                        row(tag.name, icon: "tag", count: tagCount(tag.id), selected: selectedTags.contains(tag.id), multi: true) {
                            var next = selectedTags
                            if next.contains(tag.id) { next.remove(tag.id) } else { next.insert(tag.id) }
                            setTags(next)
                        }
                    }
                    Button {
                        draft = ""
                        addingTag = true
                    } label: {
                        Label("新建标签", systemImage: "plus")
                    }
                } header: {
                    HStack {
                        Text("标签（多选，书要同时有这些标签）")
                        Spacer()
                        NavigationLink { ShelfTagsList(closable: false) } label: { Text("管理") }
                            .font(.themed(.footnote))
                            .textCase(nil)
                    }
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("清除") {
                        groupRaw = ""
                        tagsRaw = ""
                    }
                    .disabled(selectedGroup == nil && selectedTags.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
            .alert("新建分组", isPresented: $addingGroup) {
                TextField("分组名称", text: $draft)
                Button("取消", role: .cancel) {}
                Button("创建") { store.addGroup(draft) }
            }
            .alert("新建标签", isPresented: $addingTag) {
                TextField("标签名称", text: $draft)
                Button("取消", role: .cancel) {}
                Button("创建") { store.addTag(draft) }
            }
        }
    }

    private func row(_ title: String, icon: String, count: Int?, selected: Bool, multi: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
                Text(title).foregroundStyle(.primary).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").font(.themed(.footnote).monospacedDigit()).foregroundStyle(.secondary) }
                Image(systemName: selected ? "checkmark.circle.fill" : (multi ? "circle" : "circle"))
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.5)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 给一本或几本书打标签：每个标签一行，全都有 = 勾、部分有 = 半选（横杠）、都没有 = 空圈。
/// 半选的标签不点就保持各书原样；点一下变成「全都加上」，再点「全都去掉」
struct ShelfTagPicker: View {
    let targets: [UUID]
    @ObservedObject private var store = ShelfStore.shared
    @Environment(\.dismiss) private var dismiss
    /// 改动：true = 全加，false = 全去；没有记录 = 保持原样
    @State private var changes: [UUID: Bool] = [:]
    @State private var newName = ""

    private enum Mark { case all, some, none }

    private func original(_ tag: UUID) -> Mark {
        let count = targets.filter { store.tagIDs(of: $0).contains(tag) }.count
        if count == 0 { return .none }
        return count == targets.count ? .all : .some
    }

    private func mark(_ tag: UUID) -> Mark {
        if let change = changes[tag] { return change ? .all : .none }
        return original(tag)
    }

    private func toggle(_ tag: UUID) {
        switch mark(tag) {
        case .all: changes[tag] = false
        case .some, .none: changes[tag] = true
        }
        // 点回原样就不算改动
        if let change = changes[tag], (change && original(tag) == .all) || (!change && original(tag) == .none) {
            changes.removeValue(forKey: tag)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").foregroundStyle(.secondary).frame(width: 22)
                        TextField("新标签名称", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(addTag)
                        Button("添加", action: addTag)
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .glassListRow()
                Section {
                    if store.tags.isEmpty {
                        Text("还没有标签，在上面输入名称添加。")
                            .font(.themed(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.tags) { tag in
                        Button {
                            toggle(tag.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "tag").foregroundStyle(.secondary).frame(width: 22)
                                Text(tag.name).foregroundStyle(.primary)
                                Spacer()
                                markView(mark(tag.id))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    if targets.count > 1 {
                        Text("横杠表示选中的书里只有一部分有这个标签，不点就保持原样。")
                    }
                }
                .glassListRow()
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(targets.count == 1 ? "标签" : "给 \(targets.count) 本书打标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        let add = Set(changes.filter { $0.value }.keys)
                        let remove = Set(changes.filter { !$0.value }.keys)
                        if !add.isEmpty || !remove.isEmpty { store.updateTags(adding: add, removing: remove, for: targets) }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func addTag() {
        guard let tag = store.addTag(newName) else { return }
        changes[tag.id] = true
        if original(tag.id) == .all { changes.removeValue(forKey: tag.id) }
        newName = ""
    }

    @ViewBuilder
    private func markView(_ mark: Mark) -> some View {
        switch mark {
        case .all:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.tint)
        case .some:
            Image(systemName: "minus.circle.fill").font(.system(size: 20)).foregroundStyle(.tint)
        case .none:
            Image(systemName: "circle").font(.system(size: 20)).foregroundStyle(Color.secondary.opacity(0.5))
        }
    }
}

/// 管理书架分组：新建、重命名、排序、删除（删除分组不删书）。closable：作为弹出页时右上角有「完成」
struct ShelfGroupsList: View {
    var closable = false
    @ObservedObject private var store = ShelfStore.shared
    /// 只数书架上的书（回收站里的书还留着分组关系，恢复时用，不算在内）
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 计数不算藏起来的私密书（v0.63.0）
    private var books: [Book] { privacy.visible(allBooks) }
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: ShelfStore.Group?
    @State private var name = ""
    @State private var adding = false
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false

    var body: some View {
        List { Group {
            if store.groups.isEmpty {
                Text("还没有分组。分组可以把书按类别放在一起，在书架的筛选里选。")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
            }
            ForEach(store.groups) { group in
                SelectableRow(id: group.id, isSelecting: isSelecting, selection: $selection) {
                    Button {
                        name = group.name
                        renaming = group
                    } label: {
                        HStack {
                            Label(group.name, systemImage: "folder")
                            Spacer()
                            Text("\(books.filter { store.group(of: $0.id) == group.id }.count) 本").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .onDelete { offsets in
                // 先取出要删的分组 id 再逐个删：边删边按下标取会删错（甚至越界）
                let ids = offsets.filter { store.groups.indices.contains($0) }.map { store.groups[$0].id }
                for id in ids { store.deleteGroup(id) }
            }
            .onMove { store.moveGroups(from: $0, to: $1) }
        }.glassListRow() }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
        .navigationTitle("管理分组")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: store.groups.isEmpty) { selection.removeAll() }
            }
            if !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        name = ""
                        adding = true
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新建分组")
                }
                if closable {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }.fontWeight(.semibold)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: store.groups.map(\.id), unit: "个", hint: "点分组选择，拖动右侧把手排序", actions: [
                    BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                ])
            }
        }
        .confirmationDialog("删除选中的 \(selection.count) 个分组？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                for id in selection { store.deleteGroup(id) }
                selection.removeAll()
                if store.groups.isEmpty { isSelecting = false }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除分组，书会回到「全部」里，不会被删除。")
        }
        .alert("重命名分组", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("分组名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { if let group = renaming { store.rename(group.id, to: name) } }
        }
        .alert("新建分组", isPresented: $adding) {
            TextField("分组名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("创建") { store.addGroup(name) }
        }
    }
}

/// 管理标签：新建、重命名（改成已有的名字会合并）、排序、删除（删除标签不删书）
struct ShelfTagsList: View {
    var closable = false
    @ObservedObject private var store = ShelfStore.shared
    @Query private var allBooks: [Book]
    @ObservedObject private var privacy = PrivateShelf.shared
    /// 计数不算藏起来的私密书（v0.63.0）
    private var books: [Book] { privacy.visible(allBooks) }
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: ShelfStore.Tag?
    @State private var name = ""
    @State private var adding = false
    @State private var isSelecting = false
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false

    private func count(_ tag: UUID) -> Int {
        books.filter { store.tagIDs(of: $0.id).contains(tag) }.count
    }

    var body: some View {
        List { Group {
            if store.tags.isEmpty {
                Text("还没有标签。一本书可以有多个标签，在书架的筛选里可以选几个标签一起筛。")
                    .font(.themed(.subheadline))
                    .foregroundStyle(.secondary)
            }
            ForEach(store.tags) { tag in
                SelectableRow(id: tag.id, isSelecting: isSelecting, selection: $selection) {
                    Button {
                        name = tag.name
                        renaming = tag
                    } label: {
                        HStack {
                            Label(tag.name, systemImage: "tag")
                            Spacer()
                            Text("\(count(tag.id)) 本").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .onDelete { offsets in
                let ids = offsets.filter { store.tags.indices.contains($0) }.map { store.tags[$0].id }
                for id in ids { store.deleteTag(id) }
            }
            .onMove { store.moveTags(from: $0, to: $1) }
        }.glassListRow() }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
        .navigationTitle("管理标签")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectModeButton(isSelecting: $isSelecting, disabled: store.tags.isEmpty) { selection.removeAll() }
            }
            if !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        name = ""
                        adding = true
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新建标签")
                }
                if closable {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }.fontWeight(.semibold)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                BatchSelectionBar(selection: $selection, all: store.tags.map(\.id), unit: "个", hint: "点标签选择，拖动右侧把手排序", actions: [
                    BatchAction(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
                ])
            }
        }
        .confirmationDialog("删除选中的 \(selection.count) 个标签？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                for id in selection { store.deleteTag(id) }
                selection.removeAll()
                if store.tags.isEmpty { isSelecting = false }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除标签，书不会被删除。")
        }
        .alert("重命名标签", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("标签名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") { if let tag = renaming { store.renameTag(tag.id, to: name) } }
        } message: {
            Text("改成已有标签的名字时，两个标签会合并。")
        }
        .alert("新建标签", isPresented: $adding) {
            TextField("标签名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("创建") { store.addTag(name) }
        }
    }
}
