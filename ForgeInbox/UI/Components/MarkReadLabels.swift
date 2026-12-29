import Foundation

extension AdapterCapabilities {
    /// The title of the action that marks one item read, or done for services with to-dos.
    var markReadTitle: String {
        contains(.marksDone)
            ? String(localized: "Mark as Done", comment: "Tooltip and menu item for services with to-dos, such as GitLab: marks one to-do done.")
            : String(localized: "Mark as Read", comment: "Tooltip and menu item: marks one notification read.")
    }

    /// The title of the action that marks a group's items read, or done for services with to-dos.
    var markAllReadTitle: String {
        contains(.marksDone)
            ? String(localized: "Mark All Done", comment: "Group header tooltip for services with to-dos, such as GitLab: marks the group's to-dos done.")
            : String(localized: "Mark All Read", comment: "Group header tooltip: marks the group's notifications read.")
    }
}
