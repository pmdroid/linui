import GitHubAPI
import SwiftUI

struct ReviewHunkContext: View {
    var range: Range<Int>
    var ref: PullRequestRef
    var path: String
    var sha: String
    var client: PullRequestDiffClient

    @State private var lines: [Substring]?
    @State private var count = 0
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if count < range.count {
                Button(isLoading ? "Loading context…" : "Expand context", action: expand)
                    .disabled(isLoading)
                    .buttonStyle(.borderless)
            }
            if failed {
                Text("Couldn't load context.")
                    .foregroundStyle(.secondary)
            }
            if let lines {
                ForEach(
                    max(range.lowerBound, range.upperBound - count) ..< range.upperBound,
                    id: \.self
                ) { number in
                    if lines.indices.contains(number - 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(number)").foregroundStyle(.secondary).frame(
                                width: 40,
                                alignment: .trailing
                            )
                            Text(lines[number - 1]).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .font(.caption.monospaced())
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func expand() {
        if lines != nil {
            count += 20
            return
        }
        isLoading = true
        failed = false
        Task {
            defer { isLoading = false }
            do {
                lines = try await client.fileText(ref, path: path, sha: sha)
                    .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                count = 20
            } catch {
                failed = true
            }
        }
    }
}
