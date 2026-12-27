import SwiftUI

/// Apple HIG Typography (macOS): use SF Pro and semantic system text styles
/// rather than hardcoded point sizes. macOS semantic sizes on this SDK:
/// largeTitle = 26pt, title3 = 15pt, headline/body = 13pt, body = 13pt,
/// footnote = 10pt, caption = 10pt (10pt is the minimum text size we allow).
enum SpkType {
    static let hudBody = Font.system(.body).weight(.medium)
    static let hudAlert = Font.largeTitle.bold()
    static let toastTitle = Font.title3.weight(.medium)
    static let toastAction = Font.body
    static let toastCaption = Font.callout
}
