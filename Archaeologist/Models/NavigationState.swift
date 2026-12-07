import Foundation
import CoreGraphics

public struct NavigationState: Equatable {
    public let fileURL: URL
    public let revision: String
    public let vcsType: VCSType

    public init(fileURL: URL, revision: String, vcsType: VCSType) {
        self.fileURL = fileURL.standardizedFileURL
        self.revision = revision
        self.vcsType = vcsType
    }

    public static func == (lhs: NavigationState, rhs: NavigationState) -> Bool {
        return lhs.fileURL.standardizedFileURL.path == rhs.fileURL.standardizedFileURL.path &&
               lhs.revision == rhs.revision &&
               lhs.vcsType == rhs.vcsType
    }
}

// MARK: - Timeline Drag Scroll Tracking

public struct CodeScrollSnapshot: Equatable {
    public let topDisplayIndex: Int
    public let subLineOffset: CGFloat

    public init(topDisplayIndex: Int, subLineOffset: CGFloat) {
        self.topDisplayIndex = topDisplayIndex
        self.subLineOffset = subLineOffset
    }
}

public enum TimelineScrollTarget: Equatable {
    case line(displayIndex: Int, subLineOffset: CGFloat)
    case bottom
}

public struct TimelineScrollRequest: Equatable {
    public let id: UUID
    public let commitId: String
    public let target: TimelineScrollTarget

    public init(id: UUID = UUID(), commitId: String, target: TimelineScrollTarget) {
        self.id = id
        self.commitId = commitId
        self.target = target
    }
}

public struct TimelineScrollAnchor: Equatable {
    public let commitId: String
    public let nonRemovedLines: [String]
    public let anchorLineIndex: Int
    public let anchorDisplayIndex: Int
    public let showDeletedLinesAtAnchor: Bool
    public let subLineOffset: CGFloat
    public let isAtEOF: Bool
    public let removedAnchorContent: String?

    public init(
        commitId: String,
        nonRemovedLines: [String],
        anchorLineIndex: Int,
        anchorDisplayIndex: Int,
        showDeletedLinesAtAnchor: Bool,
        subLineOffset: CGFloat,
        isAtEOF: Bool,
        removedAnchorContent: String? = nil
    ) {
        self.commitId = commitId
        self.nonRemovedLines = nonRemovedLines
        self.anchorLineIndex = anchorLineIndex
        self.anchorDisplayIndex = anchorDisplayIndex
        self.showDeletedLinesAtAnchor = showDeletedLinesAtAnchor
        self.subLineOffset = subLineOffset
        self.isAtEOF = isAtEOF
        self.removedAnchorContent = removedAnchorContent
    }
}

public enum CodeScrollTracker {
    public static func cleanLine(_ str: String) -> String {
        str.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
    }

    /// Captures the scroll anchor from the currently displayed revision when timeline dragging begins.
    public static func makeAnchor(
        commitId: String,
        content: FileRevisionContent,
        showDeletedLines: Bool,
        snapshot: CodeScrollSnapshot
    ) -> TimelineScrollAnchor {
        let activeLines = showDeletedLines ? content.textLines : content.nonRemovedLines
        let nonRemoved = content.nonRemovedLines.map { cleanLine($0.content) }
        let clampedSubOffset = max(0, snapshot.subLineOffset)

        guard !activeLines.isEmpty, !nonRemoved.isEmpty else {
            return TimelineScrollAnchor(
                commitId: commitId,
                nonRemovedLines: nonRemoved,
                anchorLineIndex: 0,
                anchorDisplayIndex: 0,
                showDeletedLinesAtAnchor: showDeletedLines,
                subLineOffset: 0,
                isAtEOF: true,
                removedAnchorContent: nil
            )
        }

        let clampedDisplayIndex = max(0, min(activeLines.count - 1, snapshot.topDisplayIndex))

        if !showDeletedLines {
            return TimelineScrollAnchor(
                commitId: commitId,
                nonRemovedLines: nonRemoved,
                anchorLineIndex: clampedDisplayIndex,
                anchorDisplayIndex: clampedDisplayIndex,
                showDeletedLinesAtAnchor: false,
                subLineOffset: clampedSubOffset,
                isAtEOF: false,
                removedAnchorContent: nil
            )
        }

        var nonRemovedBefore = 0
        for i in 0..<clampedDisplayIndex {
            if activeLines[i].changeType != .removed {
                nonRemovedBefore += 1
            }
        }

        let topLine = activeLines[clampedDisplayIndex]
        if topLine.changeType != .removed {
            return TimelineScrollAnchor(
                commitId: commitId,
                nonRemovedLines: nonRemoved,
                anchorLineIndex: min(nonRemovedBefore, nonRemoved.count - 1),
                anchorDisplayIndex: clampedDisplayIndex,
                showDeletedLinesAtAnchor: true,
                subLineOffset: clampedSubOffset,
                isAtEOF: false,
                removedAnchorContent: nil
            )
        } else {
            let remContent = cleanLine(topLine.content)
            if nonRemovedBefore < nonRemoved.count {
                return TimelineScrollAnchor(
                    commitId: commitId,
                    nonRemovedLines: nonRemoved,
                    anchorLineIndex: nonRemovedBefore,
                    anchorDisplayIndex: clampedDisplayIndex,
                    showDeletedLinesAtAnchor: true,
                    subLineOffset: clampedSubOffset,
                    isAtEOF: false,
                    removedAnchorContent: remContent
                )
            } else {
                return TimelineScrollAnchor(
                    commitId: commitId,
                    nonRemovedLines: nonRemoved,
                    anchorLineIndex: nonRemoved.count,
                    anchorDisplayIndex: clampedDisplayIndex,
                    showDeletedLinesAtAnchor: true,
                    subLineOffset: clampedSubOffset,
                    isAtEOF: true,
                    removedAnchorContent: remContent
                )
            }
        }
    }

    /// Maps an anchor top line from the drag-start revision onto `targetContent`.
    /// - If the anchored line still exists in `targetContent`, it remains the top line.
    /// - Otherwise, the first line after it that still exists in `targetContent` becomes the top line.
    /// - If no line at or after the anchored line exists in `targetContent`, scrolls to the bottom.
    public static func targetScroll(
        from anchor: TimelineScrollAnchor,
        to targetContent: FileRevisionContent,
        targetCommitId: String,
        showDeletedLines: Bool
    ) -> TimelineScrollTarget {
        let targetActiveLines = showDeletedLines ? targetContent.textLines : targetContent.nonRemovedLines
        guard !targetActiveLines.isEmpty else {
            return .line(displayIndex: 0, subLineOffset: 0)
        }

        if targetCommitId == anchor.commitId && showDeletedLines == anchor.showDeletedLinesAtAnchor {
            let clamped = max(0, min(targetActiveLines.count - 1, anchor.anchorDisplayIndex))
            return .line(displayIndex: clamped, subLineOffset: anchor.subLineOffset)
        }

        let targetNonRemoved = targetContent.nonRemovedLines.map { cleanLine($0.content) }
        guard !targetNonRemoved.isEmpty else {
            return .line(displayIndex: 0, subLineOffset: 0)
        }

        let source = anchor.nonRemovedLines
        guard !source.isEmpty else {
            return .line(displayIndex: 0, subLineOffset: 0)
        }

        func displayIndex(forNonRemovedIndex nrIndex: Int) -> Int {
            if !showDeletedLines {
                return max(0, min(targetActiveLines.count - 1, nrIndex))
            }
            var count = 0
            for (idx, line) in targetActiveLines.enumerated() {
                if line.changeType != .removed {
                    if count == nrIndex {
                        return idx
                    }
                    count += 1
                }
            }
            return max(0, targetActiveLines.count - 1)
        }

        let n = source.count
        let m = targetNonRemoved.count

        // Strip common prefix and suffix to avoid unnecessary diff work.
        var p = 0
        let minLen = min(n, m)
        while p < minLen && source[p] == targetNonRemoved[p] {
            p += 1
        }

        var s = 0
        let maxSuffix = min(n - p, m - p)
        while s < maxSuffix && source[n - 1 - s] == targetNonRemoved[m - 1 - s] {
            s += 1
        }

        let anchorIdx = anchor.anchorLineIndex
        var targetNonRemovedIdx: Int? = nil
        var isExactMatch = false
        var prevTargetIdx = -1

        let needsDiff: Bool = {
            if anchor.isAtEOF {
                return anchor.removedAnchorContent != nil
            }
            if anchor.removedAnchorContent != nil {
                // Need prevTargetIdx too when anchorIdx - 1 falls in the middle slice
                let anchorInMid = (anchorIdx >= p && anchorIdx < n - s)
                let prevInMid = (anchorIdx > 0 && (anchorIdx - 1) >= p && (anchorIdx - 1) < n - s)
                return anchorInMid || prevInMid
            }
            return anchorIdx >= p && anchorIdx < n - s
        }()

        if !needsDiff {
            if !anchor.isAtEOF {
                if anchorIdx < p {
                    targetNonRemovedIdx = anchorIdx
                    isExactMatch = (anchor.removedAnchorContent == nil)
                } else if anchorIdx >= n - s {
                    targetNonRemovedIdx = m - (n - anchorIdx)
                    isExactMatch = (anchor.removedAnchorContent == nil)
                }
            }
            if anchorIdx > 0 {
                let prevIdx = anchorIdx - 1
                if prevIdx < p {
                    prevTargetIdx = prevIdx
                } else if prevIdx >= n - s {
                    prevTargetIdx = m - (n - prevIdx)
                }
            }
        } else {
            let midSource = Array(source[p..<(n - s)])
            let midTarget = Array(targetNonRemoved[p..<(m - s)])
            let diff = midTarget.difference(from: midSource)

            var removedMid = Set<Int>()
            for change in diff.removals {
                if case .remove(let offset, _, _) = change {
                    removedMid.insert(offset)
                }
            }

            var insertedMid = Set<Int>()
            for change in diff.insertions {
                if case .insert(let offset, _, _) = change {
                    insertedMid.insert(offset)
                }
            }

            var survivingTargetMid: [Int] = []
            survivingTargetMid.reserveCapacity(midTarget.count - insertedMid.count)
            for j in 0..<midTarget.count where !insertedMid.contains(j) {
                survivingTargetMid.append(j)
            }

            if p > 0 {
                prevTargetIdx = p - 1
            }

            let midAnchor = anchorIdx - p
            var survivingPos = 0
            for i in 0..<midSource.count {
                if !removedMid.contains(i) {
                    let mappedTarget = p + survivingTargetMid[survivingPos]
                    survivingPos += 1
                    if i < midAnchor {
                        prevTargetIdx = mappedTarget
                    } else if targetNonRemovedIdx == nil {
                        targetNonRemovedIdx = mappedTarget
                        isExactMatch = (i == midAnchor && anchor.removedAnchorContent == nil)
                        break
                    }
                }
            }

            if !anchor.isAtEOF && targetNonRemovedIdx == nil {
                if anchorIdx >= n - s {
                    targetNonRemovedIdx = m - (n - anchorIdx)
                    isExactMatch = (anchor.removedAnchorContent == nil)
                } else if s > 0 {
                    // All remaining lines in midSource were removed; first surviving line is start of common suffix
                    targetNonRemovedIdx = m - s
                    isExactMatch = false
                }
            }
        }

        // If the drag started on a `.removed` line, check if that removed line exists
        // in the gap between the previous surviving line and the next surviving line.
        if let remContent = anchor.removedAnchorContent {
            let searchStart = max(0, prevTargetIdx + 1)
            let searchEnd = targetNonRemovedIdx ?? m
            if searchStart < searchEnd {
                for r in searchStart..<searchEnd {
                    if targetNonRemoved[r] == remContent {
                        targetNonRemovedIdx = r
                        isExactMatch = true
                        break
                    }
                }
            }
        }

        guard let finalNonRemovedIdx = targetNonRemovedIdx else {
            return .bottom
        }

        let displayIdx = displayIndex(forNonRemovedIndex: finalNonRemovedIdx)
        let subOffset: CGFloat = isExactMatch ? anchor.subLineOffset : 0
        return .line(displayIndex: displayIdx, subLineOffset: subOffset)
    }
}
