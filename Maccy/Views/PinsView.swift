import Defaults
import SwiftUI
import UniformTypeIdentifiers

enum PinReorderDrag {
  static let contentType = UTType(exportedAs: "org.p0deje.Maccy.pin-reorder")
}

extension View {
  /// Drag-and-drop for one section of pins: reorders inside it and accepts pins
  /// dragged from another section, moving them into `folder` (`nil` = loose).
  @MainActor
  func pinDragContainer(_ items: [HistoryItemDecorator], folder: String?, appState: AppState) -> some View {
    let history = appState.history
    let navigator = appState.navigator
    return draggableContainer(
      items: items,
      contentType: PinReorderDrag.contentType,
      dragPreview: { draggedItems in
        MultipleSelectionListView(items: draggedItems) { previous, item, next, index in
          HistoryItemView(item: item, previous: previous, next: next, index: index)
        }
        .background(.regularMaterial)
        .clipShape(SelectionAppearance.none.rect(cornerRadius: Popup.cornerRadius))
      },
      selection: Binding(get: { navigator.selection }, set: { navigator.selection = $0 }),
      draggedItems: Binding(get: { history.draggedPins }, set: { history.draggedPins = $0 }),
      moveAction: { source, destination in
        withAnimation(.default.speed(2)) {
          history.movePins(in: items, from: source, to: destination)
        }
      },
      foreignDropAction: { dragged, target in
        history.movePins(dragged, toFolder: folder, before: target)
      }
    )
  }

  /// Drop onto free space of a section: moves pins from elsewhere into `folder`.
  @MainActor
  func pinFolderDropTarget(_ folder: String?, appState: AppState, isTargeted: Binding<Bool>? = nil) -> some View {
    onDrop(of: [PinReorderDrag.contentType], isTargeted: isTargeted) { _ in
      let history = appState.history
      let moving = history.draggedPins.filter { $0.folderName != folder }
      guard !moving.isEmpty else { return false }
      history.movePins(moving, toFolder: folder)
      return true
    }
  }
}

/// A folder entry in the pinned area. Its contents open in a panel beside the
/// popup rather than expanding the list downwards.
private struct FolderRowView: View {
  let name: String
  let count: Int
  let isOpen: Bool
  var isDropTarget: Bool = false
  let onFrameChange: (CGRect) -> Void
  let onHover: (Bool) -> Void
  let onTap: () -> Void

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: isOpen ? "folder.fill" : "folder")
        .font(.system(size: 10))
        .foregroundStyle(isOpen ? Color.white : .secondary)
        .frame(width: 12)

      Text(verbatim: name)
        .lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(isOpen ? Color.white : .primary)

      Spacer(minLength: 4)

      Text(verbatim: "\(count)")
        .font(.caption2)
        .foregroundStyle(isOpen ? Color.white : .secondary)

      Image(systemName: "chevron.right")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(isOpen ? Color.white : .secondary)
    }
    .padding(.horizontal, 10)
    .frame(minHeight: Popup.itemHeight)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      isOpen ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.001),
      in: .rect(cornerRadius: Popup.cornerRadius)
    )
    .overlay(
      RoundedRectangle(cornerRadius: Popup.cornerRadius)
        .stroke(Color.accentColor, lineWidth: isDropTarget ? 2 : 0)
    )
    .background(
      GeometryReader { geo in
        Color.clear
          .onChange(of: geo.frame(in: .global), initial: true) { _, frame in
            onFrameChange(frame)
          }
      }
    )
    .onHover(perform: onHover)
    .onTapGesture(perform: onTap)
  }
}

/// Pinned items: the ones outside any folder are listed exactly like stock
/// Maccy, with the folders following underneath.
struct PinsView: View {
  @Environment(AppState.self) private var appState
  @Environment(ModifierFlags.self) private var modifierFlags
  @Environment(\.scenePhase) private var scenePhase

  @Default(.pinFolders) private var folders

  /// Every pinned row, folder members included.
  var items: [HistoryItemDecorator]

  @State private var openFolder: String?
  @State private var rowFrames: [String: CGRect] = [:]
  @State private var rowHovered: String?
  @State private var flyoutHovered: Bool = false
  @State private var hoverTask: Task<Void, Never>?
  @State private var dropTargetFolder: String?

  private static let hoverOpenDelay: Duration = .milliseconds(180)
  private static let hoverCloseDelay: Duration = .milliseconds(250)

  private var sections: (loose: [HistoryItemDecorator], folders: [FolderSection<HistoryItemDecorator>]) {
    FolderRegistry.group(items, folderOf: \.folderName)
  }

  var body: some View {
    let sections = sections

    VStack(spacing: 0) {
      looseItems(sections.loose.filter(\.isVisible))

      ForEach(sections.folders, id: \.name) { folder in
        FolderRowView(
          name: folder.name,
          count: folder.items.count,
          isOpen: openFolder == folder.name,
          isDropTarget: dropTargetFolder == folder.name,
          onFrameChange: { rowFrames[folder.name] = $0 },
          onHover: { hovering in
            rowHovered = hovering ? folder.name : nil
            scheduleHoverUpdate(for: folder.name, hovering: hovering)
          },
          onTap: {
            hoverTask?.cancel()
            if openFolder == folder.name {
              close()
            } else {
              open(folder.name)
            }
          }
        )
        .pinFolderDropTarget(
          folder.name,
          appState: appState,
          isTargeted: Binding(
            get: { dropTargetFolder == folder.name },
            set: { dropTargetFolder = $0 ? folder.name : (dropTargetFolder == folder.name ? nil : dropTargetFolder) }
          )
        )
      }
    }
    // Pins dropped on free space of the pinned area leave their folder.
    .pinFolderDropTarget(nil, appState: appState)
    .onChange(of: scenePhase) {
      if scenePhase != .active { close() }
    }
    .onChange(of: items.map(\.id)) {
      // Keep the open flyout in sync with pins being added, removed or moved.
      guard let openFolder else { return }

      if sections.folders.contains(where: { $0.name == openFolder }) {
        open(openFolder)
      } else {
        close()
      }
    }
    .onDisappear(perform: close)
    .excludeFromWindowMovableByBackground()
  }

  /// Loose pins, reorderable by drag and drop while not searching.
  @ViewBuilder
  private func looseItems(_ loose: [HistoryItemDecorator]) -> some View {
    if appState.history.searchQuery.isEmpty {
      MultipleSelectionListView(items: loose) { previous, item, next, index in
        HistoryItemView(item: item, previous: previous, next: next, index: index)
          .draggableItem(item)
      }
      .pinDragContainer(loose, folder: nil, appState: appState)
    } else {
      MultipleSelectionListView(items: loose) { previous, item, next, index in
        HistoryItemView(item: item, previous: previous, next: next, index: index)
      }
    }
  }

  private func open(_ folder: String) {
    guard let section = sections.folders.first(where: { $0.name == folder }) else {
      close()
      return
    }

    openFolder = folder
    FolderFlyoutPanel.shared.show(
      folder: folder,
      items: section.items,
      rowFrame: rowFrames[folder] ?? .zero,
      modifierFlags: modifierFlags
    ) { hovering in
      flyoutHovered = hovering
      scheduleHoverUpdate(for: folder, hovering: hovering)
    }
  }

  private func close() {
    hoverTask?.cancel()
    openFolder = nil
    rowHovered = nil
    flyoutHovered = false
    FolderFlyoutPanel.shared.hide()
  }

  /// Opens on hover after a short delay and closes once the pointer has left
  /// both the row and the flyout, so moving between them does not flicker.
  private func scheduleHoverUpdate(for folder: String, hovering: Bool) {
    // While dragging, keep the flyout as it is: it may be the drag source.
    guard !appState.navigator.isDragAndDropInProgress else { return }

    hoverTask?.cancel()
    hoverTask = Task { @MainActor in
      try? await Task.sleep(for: hovering ? Self.hoverOpenDelay : Self.hoverCloseDelay)
      guard !Task.isCancelled, !appState.navigator.isDragAndDropInProgress else { return }

      if hovering {
        if openFolder != folder { open(folder) }
      } else if rowHovered == nil, !flyoutHovered {
        close()
      }
    }
  }
}
