#if os(macOS)
import Foundation

public enum OwnerMarkdown {
    public struct Block {
        public let text: AttributedString
        public let components: [PresentationIntent.IntentType]
    }

    public static func permitsLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    public static func blocks(_ text: String) -> [Block] {
        guard let parsed = try? AttributedString(markdown: text), !parsed.characters.isEmpty else {
            return [.init(text: AttributedString(text), components: [])]
        }

        var blocks: [Block] = []
        var start = parsed.startIndex
        var components: [PresentationIntent.IntentType] = []
        for run in parsed.runs {
            let next = run.presentationIntent?.components ?? []
            if next != components {
                if start != run.range.lowerBound {
                    blocks.append(.init(text: safeText(parsed[start..<run.range.lowerBound]), components: components))
                }
                components = next
                start = run.range.lowerBound
            }
        }
        blocks.append(.init(text: safeText(parsed[start..<parsed.endIndex]), components: components))
        return blocks
    }

    private static func safeText(_ input: AttributedSubstring) -> AttributedString {
        var text = AttributedString(input)
        for run in text.runs {
            if run.imageURL != nil {
                text[run.range].imageURL = nil
                text[run.range].link = nil
            } else if let link = run.link, !permitsLink(link) {
                text[run.range].link = nil
            }
        }
        return text
    }
}
#endif
