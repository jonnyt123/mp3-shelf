import Foundation

/// A pure playback-order state machine. It keeps the original playlist intact,
/// uses every song in a shuffled cycle before repeating, and makes Back/Next
/// reversible without changing the user's library or playlist order.
enum PlaybackLoopMode {
    case off
    case all
    case one
}

struct PlaybackOrder {
    private(set) var queueIDs: [UUID] = []
    private(set) var currentID: UUID?
    private(set) var isShuffled = false
    private var remainingShuffle: [UUID] = []
    private var playHistory: [UUID] = []
    private var nextCycleOrder: [UUID] = []
    // A deleted current recording may remain as a positional anchor until advancement.
    // It must never be selected again by repeat, shuffle, or Back.
    private var unavailableAnchor: UUID?

    private var playableIDs: [UUID] {
        queueIDs.filter { $0 != unavailableAnchor }
    }

    mutating func reset(queue ids: [UUID], current: UUID, shuffled: Bool) {
        var seen = Set<UUID>()
        queueIDs = ids.filter { seen.insert($0).inserted }
        if !seen.contains(current) { queueIDs.append(current) }
        currentID = current
        unavailableAnchor = nil
        isShuffled = shuffled
        playHistory.removeAll(keepingCapacity: true)
        remainingShuffle = shuffled ? queueIDs.filter { $0 != current }.shuffled() : []
        nextCycleOrder = shuffled ? queueIDs.shuffled() : []
    }

    // Once playback moves away from a deleted recording, discard its positional
    // anchor permanently. Otherwise clearing unavailableAnchor alone makes the
    // deleted UUID playable again on a later repeat or shuffle rebuild.
    private mutating func finishSelection(_ id: UUID) {
        if let removed = unavailableAnchor, removed != id {
            queueIDs.removeAll { $0 == removed }
            remainingShuffle.removeAll { $0 == removed }
            playHistory.removeAll { $0 == removed }
            nextCycleOrder.removeAll { $0 == removed }
        }
        currentID = id
        unavailableAnchor = nil
    }

    mutating func select(_ id: UUID) {
        // A stale Now Playing/queue action must not revive a recording that
        // disappeared from the catalog. Its UUID is only a position anchor
        // until playback moves to a surviving recording.
        guard id != unavailableAnchor else { return }
        if !queueIDs.contains(id) {
            queueIDs.append(id)
            if isShuffled { nextCycleOrder.append(id) }
        }
        if isShuffled, let currentID, currentID != id && unavailableAnchor != currentID { playHistory.append(currentID) }
        finishSelection(id)
        if isShuffled { remainingShuffle.removeAll { $0 == id } }
    }

    mutating func setShuffle(_ enabled: Bool) {
        guard enabled != isShuffled else { return }
        isShuffled = enabled
        playHistory.removeAll(keepingCapacity: true)
        remainingShuffle = enabled ? playableIDs.filter { $0 != currentID }.shuffled() : []
        nextCycleOrder = enabled ? playableIDs.shuffled() : []
    }

    mutating func retainAvailable(_ available: Set<UUID>) {
        // A recording can disappear from the catalog while its already-open
        // player is finishing. Keep that selection as a temporary queue anchor
        // so Next and natural completion can still reach surviving recordings.
        // Do not keep a removed selection if there is nothing left to play.
        let hasSuccessor = queueIDs.contains { available.contains($0) }
        let anchor = hasSuccessor ? currentID : nil
        unavailableAnchor = anchor.flatMap { available.contains($0) ? nil : $0 }
        queueIDs.removeAll { !available.contains($0) && $0 != anchor }
        remainingShuffle.removeAll { !available.contains($0) }
        playHistory.removeAll { !available.contains($0) }
        nextCycleOrder.removeAll { !available.contains($0) }
        // The removed current song may have been the final item in a shuffle
        // cycle. An empty pending cycle must not strand surviving recordings:
        // rebuild from the available library, excluding the deleted anchor.
        // This is a recovery continuation, not an ordinary repeat of a
        // completed shuffle cycle (which still obeys loop == .off).
        if isShuffled, unavailableAnchor != nil, remainingShuffle.isEmpty {
            remainingShuffle = playableIDs.shuffled()
        }
        if let selected = currentID, anchor == nil && !available.contains(selected) {
            currentID = nil
        }
    }

    mutating func next(automatic: Bool, loop: PlaybackLoopMode) -> UUID? {
        guard let currentID, !queueIDs.isEmpty else { return nil }
        if automatic && loop == .one && unavailableAnchor != currentID { return currentID }
        if isShuffled {
            if queueIDs.count == 1 && remainingShuffle.isEmpty {
                return unavailableAnchor == currentID || (automatic && loop == .off) ? nil : currentID
            }
            if remainingShuffle.isEmpty {
                // A deleted current recording is not a completed shuffle cycle.
                // Recover from the surviving library even with Repeat Off, for
                // example after the last pending song was removed from the queue.
                if automatic && loop == .off && unavailableAnchor != currentID { return nil }
                remainingShuffle = nextCycleCandidates(excluding: currentID)
                nextCycleOrder = playableIDs.shuffled()
            }
            guard !remainingShuffle.isEmpty else {
                return unavailableAnchor == currentID ? nil : (automatic && loop == .off ? nil : currentID)
            }
            let nextID = remainingShuffle.removeFirst()
            if unavailableAnchor != currentID { playHistory.append(currentID) }
            finishSelection(nextID)
            return nextID
        }
        guard let index = queueIDs.firstIndex(of: currentID) else { return nil }
        // Only the current position can be an unavailable anchor, so the
        // adjacent queue entry is playable without copying the entire suffix.
        let nextID: UUID
        if index + 1 < queueIDs.count {
            nextID = queueIDs[index + 1]
        } else if automatic && loop == .off && unavailableAnchor != currentID {
            return nil
        } else if let first = queueIDs.first, first != unavailableAnchor {
            // At the final position, the first entry is playable unless it
            // is the sole deleted anchor. Avoid filtering the entire queue.
            nextID = first
        } else {
            return nil
        }
        finishSelection(nextID)
        return nextID
    }

    mutating func previous(loop: PlaybackLoopMode) -> UUID? {
        guard let currentID, !queueIDs.isEmpty else { return nil }
        if isShuffled {
            // Catalog pruning or explicit selection can leave the current
            // recording at the top of history. Skip self-Back entries.
            while playHistory.last == currentID { playHistory.removeLast() }
            guard let previousID = playHistory.popLast() else {
                guard unavailableAnchor == currentID else { return currentID }
                guard let survivor = remainingShuffle.first ?? playableIDs.first else { return nil }
                finishSelection(survivor)
                remainingShuffle.removeAll { $0 == survivor }
                return survivor
            }
            remainingShuffle.removeAll { $0 == previousID }
            if unavailableAnchor != currentID {
                // Back must make the departed recording the immediate forward target,
                // even if a previous Back already placed it in the pending cycle.
                remainingShuffle.removeAll { $0 == currentID }
                remainingShuffle.insert(currentID, at: 0)
            }
            finishSelection(previousID)
            return previousID
        }
        guard let index = queueIDs.firstIndex(of: currentID) else { return nil }
        // The only unavailable position is the current anchor. Back at the
        // beginning must skip that anchor rather than select it again.
        let previousID: UUID
        if index > 0 {
            previousID = queueIDs[index - 1]
        } else if unavailableAnchor == currentID {
            guard queueIDs.count > 1 else { return nil }
            previousID = loop == .all ? queueIDs[queueIDs.count - 1] : queueIDs[1]
        } else {
            previousID = loop == .all ? queueIDs[queueIDs.count - 1] : currentID
        }
        finishSelection(previousID)
        return previousID
    }

    /// Expose only the current cycle's distinct pending songs for editing.
    /// Editing the queue never modifies MusicPlaylist.trackIDs.
    func editableUpcomingIDs(limit: Int = 200) -> [UUID] {
        guard limit > 0, let currentID else { return [] }
        if isShuffled { return Array(remainingShuffle.prefix(limit)) }
        guard let position = queueIDs.firstIndex(of: currentID) else { return [] }
        let pending = queueIDs.suffix(from: position + 1)
        if !pending.isEmpty { return Array(pending.prefix(limit)) }
        // Only the current position can be a deleted anchor.
        return unavailableAnchor == currentID ? Array(queueIDs.prefix(position).prefix(limit)) : []
    }

    /// Reorder the currently pending queue without resetting listening history.
    @discardableResult
    mutating func moveUpcoming(_ id: UUID, earlier: Bool) -> Bool {
        if isShuffled {
            guard let index = remainingShuffle.firstIndex(of: id) else { return false }
            let destination = earlier ? index - 1 : index + 1
            guard remainingShuffle.indices.contains(destination) else { return false }
            remainingShuffle.swapAt(index, destination)
            return true
        }
        guard let currentID, let currentIndex = queueIDs.firstIndex(of: currentID),
              let index = queueIDs.firstIndex(of: id), id != unavailableAnchor else { return false }
        // A deleted final selection remains as a positional anchor. The
        // editable recovery queue exposes survivors before that anchor;
        // permit adjacent reordering within that wrapped segment.
        if unavailableAnchor == currentID && currentIndex == queueIDs.count - 1 && index < currentIndex {
            let destination = earlier ? index - 1 : index + 1
            guard destination >= 0, destination < currentIndex else { return false }
            queueIDs.swapAt(index, destination)
            return true
        }
        guard index > currentIndex else { return false }
        let destination = earlier ? index - 1 : index + 1
        guard destination > currentIndex, queueIDs.indices.contains(destination) else { return false }
        queueIDs.swapAt(index, destination)
        return true
    }

    /// Removing an item from the listening queue leaves its library file,
    /// favorite flag and all persisted playlists completely unchanged.
    @discardableResult
    mutating func removeUpcoming(_ id: UUID) -> Bool {
        guard let currentID, id != currentID,
              let currentIndex = queueIDs.firstIndex(of: currentID),
              let index = queueIDs.firstIndex(of: id) else { return false }
        // Delayed queue actions may refer to songs that have already played.
        // Never remove listening history when an Up Next row has gone stale.
        if isShuffled {
            guard remainingShuffle.contains(id) else { return false }
        } else {
            let recovering = unavailableAnchor == currentID && currentIndex == queueIDs.count - 1
            guard index > currentIndex || (recovering && index < currentIndex) else { return false }
        }
        queueIDs.remove(at: index)
        remainingShuffle.removeAll { $0 == id }
        playHistory.removeAll { $0 == id }
        nextCycleOrder.removeAll { $0 == id }
        if unavailableAnchor == currentID && queueIDs.count == 1 {
            queueIDs.removeAll()
            unavailableAnchor = nil
            self.currentID = nil
        } else if isShuffled && unavailableAnchor == currentID && remainingShuffle.isEmpty {
            // Materialize the recovery cycle once so preview, editing and Next
            // agree on the same surviving recordings and their order.
            remainingShuffle = playableIDs.shuffled()
        }
        return true
    }

    /// Place an already queued recording immediately after the current song.
    @discardableResult
    mutating func playNext(_ id: UUID) -> Bool {
        guard let currentID, id != currentID else { return false }
        if isShuffled {
            // Pending shuffle entries are already members of the live queue.
            guard let pending = remainingShuffle.firstIndex(of: id) else { return false }
            if pending == 0 { return true }
            remainingShuffle.remove(at: pending)
            remainingShuffle.insert(id, at: 0)
            return true
        }
        guard let currentIndex = queueIDs.firstIndex(of: currentID),
              let index = queueIDs.firstIndex(of: id) else { return false }
        // Only visible upcoming rows may be promoted. A delayed action for
        // a previously played row must not rewrite listening history.
        let recovering = unavailableAnchor == currentID && currentIndex == queueIDs.count - 1
        guard index > currentIndex || (recovering && index < currentIndex) else { return false }
        let target = recovering ? 0 : currentIndex + 1
        if index == target { return true }
        // Normal promotion removes only a successor, leaving currentIndex
        // unchanged. Wrapped recovery always inserts before the first survivor.
        queueIDs.remove(at: index)
        queueIDs.insert(id, at: target)
        return true
    }

    func canAdvanceAutomatically(loop: PlaybackLoopMode) -> Bool {
        guard let currentID, !queueIDs.isEmpty else { return false }
        // A removed current recording cannot repeat; advance to survivors.
        if loop == .one && unavailableAnchor != currentID { return false }
        if isShuffled {
            return !remainingShuffle.isEmpty
                || ((unavailableAnchor == currentID || loop == .all) && queueIDs.count > 1)
        }
        guard let index = queueIDs.firstIndex(of: currentID) else { return false }
        // With distinct queue IDs and an anchor only at currentID, another
        // position is necessarily playable. Avoid scanning large queues.
        return index + 1 < queueIDs.count
            || ((unavailableAnchor == currentID || loop == .all) && queueIDs.count > 1)
    }

    private func nextCycleCandidates(excluding current: UUID, limit: Int = Int.max) -> [UUID] {
        guard limit > 0 else { return [] }
        // Both cycle order and queue are maintained by the same mutations.
        // Stop as soon as the requested preview window is filled.
        var included = Set<UUID>()
        var result: [UUID] = []
        for candidates in [nextCycleOrder, queueIDs] {
            for id in candidates where id != current && id != unavailableAnchor {
                if included.insert(id).inserted {
                    result.append(id)
                    if result.count == limit { return result }
                }
            }
        }
        return result
    }

    func upcomingIDs(limit: Int, loop: PlaybackLoopMode) -> [UUID] {
        guard limit > 0, let currentID, !queueIDs.isEmpty else { return [] }
        if loop == .one && unavailableAnchor != currentID { return [] }
        if isShuffled {
            guard queueIDs.count > 1 else { return [] }
            if remainingShuffle.isEmpty && (unavailableAnchor == currentID || loop == .all) {
                return nextCycleCandidates(excluding: currentID, limit: limit)
            }
            return Array(remainingShuffle.prefix(limit))
        }
        guard let index = queueIDs.firstIndex(of: currentID) else { return [] }
        // Queue IDs are distinct; the only unavailable ID can be the current
        // anchor. The suffix and prefix on either side are already playable.
        var result = Array(queueIDs.suffix(from: index + 1).prefix(limit))
        let recoveringAtEnd = result.isEmpty && unavailableAnchor == currentID
        if result.count < limit && (loop == .all || recoveringAtEnd) {
            result.append(contentsOf: queueIDs.prefix(index).prefix(limit - result.count))
        }
        return result
    }
}
