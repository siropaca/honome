extension RecordDraft {
  /// Reports the capture's location progress independently of the place chosen for the meal.
  public var isWaitingForLocation: Bool {
    fix == nil && capture.context.position?.source != .photo
  }
}
