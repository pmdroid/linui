import SwiftUI

extension MainWindow {
    /// The detail column, with the Live windows panel on its trailing side
    /// on the Mac when Settings › Experimental › Live windows is on.
    var detailColumn: some View {
        #if os(macOS)
            detailView
                .modifier(LiveWindowsColumn())
        #else
            detailView
        #endif
    }
}
