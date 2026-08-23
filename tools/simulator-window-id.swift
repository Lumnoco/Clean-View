import CoreGraphics
import Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    let owner = (w[kCGWindowOwnerName as String] as? String) ?? ""
    let name  = (w[kCGWindowName  as String] as? String) ?? ""
    if owner.lowercased().contains("simulator") || name.contains("CIQ") {
        let num = (w[kCGWindowNumber as String] as? Int) ?? -1
        print("\(num)\t\(owner)\t\(name)")
    }
}
