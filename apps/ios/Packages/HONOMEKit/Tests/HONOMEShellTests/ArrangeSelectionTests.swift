import Foundation
import HONOMEShell
import Testing

struct ArrangeSelectionTests {
  private let dishes = (0..<3).map { _ in UUID() }

  @Test func selectsReplacesAndClearsDishes() {
    var state = ArrangeSelection(dishes: dishes)
    #expect(state.scope == .none)
    let selected = state.toggle(dishes[1])
    #expect(selected)
    #expect(state.selected == [dishes[1]])
    #expect(state.scope == .partial)
    let deselected = state.toggle(dishes[1])
    #expect(!deselected)
    #expect(state.selected.isEmpty)
    let replaced = state.toggle(dishes[2])
    #expect(replaced)
    let unknown = state.toggle(UUID())
    #expect(!unknown)
    #expect(state.selected == [dishes[2]])
  }

  @Test func allSelectedIsDistinctFromPartialAndKeepsMealOrder() {
    var state = ArrangeSelection(dishes: dishes, selected: [dishes[2]])
    let selected = state.toggle(dishes[1])
    #expect(selected)
    let first = state.toggle(dishes[0])
    #expect(first)
    #expect(state.scope == .all)
    #expect(state.selected == dishes)
    let deselected = state.toggle(dishes[1])
    #expect(!deselected)
    #expect(state.scope == .partial)
  }

  @Test func returnsFromBothQuestionsWithTheOriginalSelection() {
    var state = ArrangeSelection(dishes: dishes, selected: [dishes[1], dishes[2]])
    let other = UUID()
    state.ask(.place(other: other))
    #expect(state.question == .place(other: other))
    let addedWhileAsking = state.toggle(dishes[0])
    #expect(!addedWhileAsking)
    let deselected = state.toggle(dishes[1])
    #expect(!deselected)
    state.back()
    #expect(state.question == nil)
    #expect(state.selected == Array(dishes.dropFirst()))
    state.ask(.name)
    #expect(state.question == .name)
    let removedWhileNaming = state.toggle(dishes[2])
    #expect(!removedWhileNaming)
    state.back()
    let first = state.toggle(dishes[0])
    #expect(first)
    #expect(state.scope == .all)
  }

  @Test func foldsAndRestoresThePanelWithoutClearingTheSelection() {
    var state = ArrangeSelection(dishes: dishes, selected: [dishes[1]], folded: true)
    #expect(state.folded)
    state.setFolded(false)
    #expect(state.selected == [dishes[1]])
    state.setFolded(true)
    #expect(state.folded)
    let deselected = state.toggle(dishes[1])
    #expect(!deselected)
    #expect(!state.folded)
  }
}
