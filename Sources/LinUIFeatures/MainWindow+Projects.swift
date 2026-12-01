import LinUICore
import SwiftUI

extension MainWindow {
    /// The sidebar's project Mute and Hide, over the account's rules. Hiding
    /// the open project goes back to All, since the project leaves the list.
    var projectControls: SidebarProjectControls? {
        guard let rules else {
            return nil
        }
        return SidebarProjectControls(rules: rules) { (projectID: String) in
            if bucketID == .project(projectID) {
                bucketID = .all
            }
        }
    }
}
