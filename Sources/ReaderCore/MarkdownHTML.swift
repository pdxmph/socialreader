import Foundation
import Markdown

enum MarkdownHTML {
    /// Renders Markdown to raw (unsanitized) HTML with swift-markdown's HTMLFormatter.
    static func render(_ md: String) -> String {
        HTMLFormatter.format(Document(parsing: md))
    }
}
