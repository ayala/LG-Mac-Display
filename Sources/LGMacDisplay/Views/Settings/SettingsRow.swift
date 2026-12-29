import SwiftUI

/// Keep dependent controls and feedback in one native Form row, with individual accessibility elements.
struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
