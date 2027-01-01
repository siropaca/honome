import SwiftUI

/// Keeps the recording sheet on the shared notice while the sheet is migrated.
struct Caution: View {
  let title: String
  let note: String

  var body: some View { NoticeRow(icon: .caution, title: title, note: note, caution: true) }
}
