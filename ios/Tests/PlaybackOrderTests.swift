import Foundation

@main
struct PlaybackOrderTests {
    static func main() {
        let songs = (0..<6).map { _ in UUID() }
        var order = PlaybackOrder()
        order.reset(queue: songs, current: songs[0], shuffled: true)
        assert(order.queueIDs == songs)
        var visited = Set([songs[0]])
        for _ in 0..<(songs.count - 1) {
            let upcoming = order.upcomingIDs(limit: 3, loop: .off)
            let next = order.next(automatic: true, loop: .off)!
            assert(upcoming.first == next, "Queue preview must match next song")
            assert(visited.insert(next).inserted, "Shuffle replayed before using all songs")
        }
        assert(visited.count == songs.count)
        assert(order.next(automatic: true, loop: .off) == nil)
        assert(!order.canAdvanceAutomatically(loop: .off))
        assert(order.next(automatic: false, loop: .off) != nil, "Manual next can restart")

        order.reset(queue: songs, current: songs[0], shuffled: true)
        let forward = order.next(automatic: true, loop: .off)!
        let subsequent = order.next(automatic: true, loop: .off)!
        assert(order.previous(loop: .off) == forward)
        assert(order.upcomingIDs(limit: 1, loop: .off).first == subsequent)
        assert(order.next(automatic: true, loop: .off) == subsequent)
        assert(order.previous(loop: .off) == forward)
        assert(order.previous(loop: .off) == songs[0])
        assert(order.previous(loop: .off) == songs[0])

        order.reset(queue: songs, current: songs[0], shuffled: false)
        assert(order.upcomingIDs(limit: 3, loop: .off) == Array(songs[1...3]))
        assert(order.next(automatic: true, loop: .one) == songs[0])
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(order.previous(loop: .off) == songs[0])
        assert(order.previous(loop: .off) == songs[0])
        order.select(songs[5])
        assert(order.next(automatic: true, loop: .off) == nil)
        assert(order.next(automatic: true, loop: .all) == songs[0])
        assert(order.previous(loop: .all) == songs[5])

        order.reset(queue: [songs[0], songs[0], songs[1]], current: songs[0], shuffled: false)
        assert(order.queueIDs == [songs[0], songs[1]])
        order.select(songs[2])
        assert(order.queueIDs == [songs[0],songs[1],songs[2]])
        order.setShuffle(true)
        assert(order.upcomingIDs(limit: 5, loop: .all).count == 2)
        order.retainAvailable(Set([songs[1],songs[2]]))
        assert(!order.queueIDs.contains(songs[0]))
        assert(order.queueIDs.count == 2)
        assert(order.currentID == songs[2])
        order.retainAvailable(Set([songs[1]]))
        assert(order.currentID == songs[2], "Removed current song remains a recovery anchor")
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(order.queueIDs == [songs[1]])

        order.reset(queue: [songs[0]], current: songs[0], shuffled: true)
        assert(order.next(automatic: true, loop: .off) == nil)
        assert(order.next(automatic: true, loop: .all) == songs[0])
        assert(order.upcomingIDs(limit: 3, loop: .all).isEmpty)
        // Crossfade requires a different recording; natural repeat still works.
        order.reset(queue: [songs[0]], current: songs[0], shuffled: false)
        assert(!order.canAdvanceAutomatically(loop: .all))
        assert(order.upcomingIDs(limit: 3, loop: .all).isEmpty,
               "Single-track repeat must not advertise a separate upcoming recording")
        assert(order.next(automatic: true, loop: .all) == songs[0])
        order.reset(queue: [songs[0], songs[1]], current: songs[1], shuffled: false)
        assert(order.canAdvanceAutomatically(loop: .all))
        assert(!order.canAdvanceAutomatically(loop: .off))
        assert(order.next(automatic: true, loop: .all) == songs[0])
        order.retainAvailable(Set([songs[1]]))
        assert(order.canAdvanceAutomatically(loop: .off), "Deleted current must still recover")
        // Editing Up Next is playback-only state. Saved source order remains intact.
        order.reset(queue: songs, current: songs[0], shuffled: false)
        assert(order.editableUpcomingIDs() == Array(songs.dropFirst()))
        assert(order.moveUpcoming(songs[3], earlier: true))
        assert(order.editableUpcomingIDs()[1] == songs[3])
        assert(!order.moveUpcoming(songs[1], earlier: true))
        assert(order.playNext(songs[5]))
        assert(order.editableUpcomingIDs().first == songs[5])
        assert(order.removeUpcoming(songs[2]))
        assert(!order.queueIDs.contains(songs[2]))
        assert(!order.removeUpcoming(songs[0]), "Never remove the playing song")
        assert(order.currentID == songs[0])

        order.reset(queue: songs, current: songs[0], shuffled: true)
        let shuffledPending = order.editableUpcomingIDs()
        assert(shuffledPending.count == songs.count - 1)
        assert(order.moveUpcoming(shuffledPending[1], earlier: true))
        assert(order.editableUpcomingIDs().first == shuffledPending[1])
        assert(order.playNext(shuffledPending[3]))
        assert(order.editableUpcomingIDs().first == shuffledPending[3])
        let promotedQueue = order.editableUpcomingIDs()
        assert(order.playNext(shuffledPending[3]))
        assert(order.editableUpcomingIDs() == promotedQueue)
        assert(!order.playNext(songs[0]))
        assert(!order.playNext(UUID()))
        assert(order.editableUpcomingIDs() == promotedQueue)
        assert(order.removeUpcoming(shuffledPending[2]))
        assert(!order.editableUpcomingIDs().contains(shuffledPending[2]))
        assert(order.next(automatic: true, loop: .off) == shuffledPending[3])
        assert(order.queueIDs.count == songs.count - 1)

        order.reset(queue: songs, current: songs[2], shuffled: false)
        assert(!order.removeUpcoming(songs[0]), "Stale Up Next action must preserve previous songs")
        assert(order.queueIDs == songs)
        assert(!order.playNext(songs[0]), "Stale promotion must preserve previous songs")
        assert(order.queueIDs == songs)
        assert(order.removeUpcoming(songs[3]))
        order.reset(queue: songs, current: songs[2], shuffled: false)
        order.retainAvailable(Set(songs.filter { $0 != songs[2] }))
        assert(!order.moveUpcoming(songs[0], earlier: false), "Hidden recovery rows are not editable")
        assert(!order.playNext(songs[1]), "Only visible successors can be promoted")
        assert(order.playNext(songs[4]))
        assert(order.editableUpcomingIDs().first == songs[4])
        order.reset(queue: songs, current: songs[5], shuffled: false)
        order.retainAvailable(Set(songs.dropLast()))
        assert(order.playNext(songs[1]), "Visible wrapped recovery rows can be promoted")
        assert(order.editableUpcomingIDs() == [songs[1], songs[0], songs[2], songs[3], songs[4]])
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(order.next(automatic: true, loop: .off) == songs[0], "Promotion must not strand remaining survivors")
        assert(!order.queueIDs.contains(songs[5]))
        order.reset(queue: songs, current: songs[0], shuffled: true)
        let played = order.next(automatic: true, loop: .off)!
        assert(!order.removeUpcoming(songs[0]), "Stale shuffled action must preserve listening history")
        assert(order.previous(loop: .off) == songs[0])
        assert(order.next(automatic: true, loop: .off) == played)
        order.reset(queue: songs, current: songs[5], shuffled: false)
        order.retainAvailable(Set(songs.dropLast()))
        assert(order.removeUpcoming(songs[1]), "Wrapped recovery queue is still editable")
        assert(!order.queueIDs.contains(songs[1]))

        for shuffled in [false, true] {
            order.reset(queue: [songs[0], songs[1]], current: songs[1], shuffled: shuffled)
            order.retainAvailable(Set([songs[0]]))
            assert(order.removeUpcoming(songs[0]))
            assert(order.queueIDs.isEmpty && order.currentID == nil,
                   "Removing the final survivor must discard the deleted recovery anchor")
            assert(order.previous(loop: .off) == nil)
            assert(order.next(automatic: true, loop: .one) == nil)

            order.reset(queue: [songs[0], songs[1]], current: songs[0], shuffled: shuffled)
            assert(order.removeUpcoming(songs[1]))
            assert(order.queueIDs == [songs[0]] && order.currentID == songs[0],
                   "A currently available recording must keep playing")
        }

        // Exhaust the pending recovery cycle while previously played survivors remain.
        order.reset(queue: Array(songs.prefix(4)), current: songs[0], shuffled: true)
        let firstSurvivor = order.next(automatic: true, loop: .off)!
        let deleted = order.next(automatic: true, loop: .off)!
        let pending = order.editableUpcomingIDs().first!
        order.retainAvailable(Set([songs[0], firstSurvivor, pending]))
        assert(order.currentID == deleted)
        assert(order.removeUpcoming(pending))
        let recovery = order.editableUpcomingIDs()
        assert(Set(recovery) == Set([songs[0], firstSurvivor]))
        assert(order.upcomingIDs(limit: 10, loop: .off) == recovery)
        assert(order.playNext(recovery[1]))
        assert(order.next(automatic: true, loop: .off) == recovery[1])
        assert(order.next(automatic: true, loop: .off) == recovery[0])
        assert(order.next(automatic: true, loop: .off) == nil)

        // Repeated explicit selections and Back must preserve immediate forward order.
        order.reset(queue: Array(songs.prefix(4)), current: songs[0], shuffled: true)
        order.select(songs[1])
        order.select(songs[2])
        assert(order.previous(loop: .off) == songs[1])
        assert(order.previous(loop: .off) == songs[0])
        assert(order.upcomingIDs(limit: 2, loop: .off) == [songs[1], songs[2]])
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(order.next(automatic: true, loop: .off) == songs[2])

        // Pruning intervening history must not make Back select the current song.
        order.reset(queue: Array(songs.prefix(3)), current: songs[0], shuffled: true)
        order.select(songs[1])
        order.select(songs[2])
        order.select(songs[1])
        order.retainAvailable(Set([songs[0], songs[1]]))
        assert(order.previous(loop: .off) == songs[0])
        assert(order.next(automatic: true, loop: .off) == songs[1])

        // Back without history during deleted-anchor recovery follows the pending queue.
        order.reset(queue: Array(songs.prefix(3)), current: songs[0], shuffled: true)
        order.retainAvailable(Set([songs[1], songs[2]]))
        assert(order.playNext(songs[2]))
        assert(order.previous(loop: .off) == songs[2])
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(!order.queueIDs.contains(songs[0]))

        // Sequential Repeat All previews must not duplicate rows or include Now Playing.
        order.reset(queue: Array(songs.prefix(3)), current: songs[1], shuffled: false)
        assert(order.upcomingIDs(limit: 10, loop: .all) == [songs[2], songs[0]])
        assert(order.upcomingIDs(limit: 1, loop: .all) == [songs[2]])
        assert(order.next(automatic: true, loop: .all) == songs[2])
        assert(order.next(automatic: true, loop: .all) == songs[0])
        assert(order.upcomingIDs(limit: 10, loop: .all) == [songs[1], songs[2]])

        // A large sequential queue needs only the requested window, even when it wraps.
        let libraryQueue = (0..<10_000).map { _ in UUID() }
        let penultimate = libraryQueue.count - 2
        order.reset(queue: libraryQueue, current: libraryQueue[penultimate], shuffled: false)
        let last = libraryQueue[penultimate + 1]
        assert(order.upcomingIDs(limit: 3, loop: .all) == [last, libraryQueue[0], libraryQueue[1]])
        assert(order.editableUpcomingIDs(limit: 3) == [last])
        assert(order.next(automatic: true, loop: .off) == last)
        order.retainAvailable(Set(libraryQueue.dropLast()))
        assert(order.upcomingIDs(limit: 3, loop: .off) == Array(libraryQueue.prefix(3)))
        assert(order.editableUpcomingIDs(limit: 3) == Array(libraryQueue.prefix(3)))
        assert(order.next(automatic: true, loop: .off) == libraryQueue[0])

        // Repeated sequential promotions preserve history and recovery order.
        order.reset(queue: libraryQueue, current: libraryQueue[1], shuffled: false)
        assert(order.playNext(last))
        let promoted = order.queueIDs
        for _ in 0..<100 { assert(order.playNext(last)) }
        assert(order.queueIDs == promoted)
        assert(!order.playNext(libraryQueue[0]))
        assert(order.next(automatic: true, loop: .off) == last)
        assert(order.previous(loop: .off) == libraryQueue[1])
        order.reset(queue: songs, current: songs[5], shuffled: false)
        order.retainAvailable(Set(songs.dropLast()))
        assert(order.playNext(songs[0]))
        assert(order.playNext(songs[3]))
        assert(order.playNext(songs[3]))
        assert(order.editableUpcomingIDs() == [songs[3], songs[0], songs[1], songs[2], songs[4]])
        assert(order.next(automatic: true, loop: .off) == songs[3])
        assert(!order.queueIDs.contains(songs[5]))

        // Manual wrapping and Repeat All must select the same first survivor.
        for automatic in [false, true] {
            order.reset(queue: libraryQueue, current: last, shuffled: false)
            assert(order.next(automatic: automatic, loop: .all) == libraryQueue[0])
            order.reset(queue: libraryQueue, current: last, shuffled: false)
            order.retainAvailable(Set(libraryQueue.dropLast()))
            assert(order.next(automatic: automatic, loop: .off) == libraryQueue[0])
            assert(!order.queueIDs.contains(last))
        }

        // A deleted middle anchor advances directly to the next surviving ID.
        order.reset(queue: libraryQueue, current: libraryQueue[1], shuffled: false)
        order.retainAvailable(Set(libraryQueue.filter { $0 != libraryQueue[1] && $0 != libraryQueue[2] }))
        assert(order.canAdvanceAutomatically(loop: .off))
        assert(order.next(automatic: true, loop: .off) == libraryQueue[3])
        assert(!order.queueIDs.contains(libraryQueue[1]))
        assert(order.upcomingIDs(limit: 2, loop: .off) == Array(libraryQueue[4...5]))

        // Back across a deleted first anchor must choose a survivor in either loop mode.
        for loop in [PlaybackLoopMode.off, .all] {
            order.reset(queue: Array(libraryQueue.prefix(3)), current: libraryQueue[0], shuffled: false)
            order.retainAvailable(Set(libraryQueue[1...2]))
            assert(order.previous(loop: loop) == (loop == .all ? libraryQueue[2] : libraryQueue[1]))
            assert(!order.queueIDs.contains(libraryQueue[0]))
        }
        order.reset(queue: libraryQueue, current: libraryQueue[9_999], shuffled: false)
        assert(order.previous(loop: .off) == libraryQueue[9_998])

        // Build shuffle cycles from the edited sequential queue on each enable.
        order.reset(queue: Array(songs.prefix(3)), current: songs[0], shuffled: false)
        assert(order.removeUpcoming(songs[1]))
        order.select(songs[3])
        for _ in 0..<2 {
            order.setShuffle(true)
            let start = order.currentID!
            var cycle = [start]
            while let song = order.next(automatic: true, loop: .off) { cycle.append(song) }
            assert(cycle.count == 3 && Set(cycle) == Set([songs[0], songs[2], songs[3]]))
            let boundaryPreview = order.upcomingIDs(limit: 3, loop: .all)
            assert(boundaryPreview.count == 2 && !boundaryPreview.contains(order.currentID!))
            for song in boundaryPreview { assert(order.next(automatic: true, loop: .all) == song) }
            order.setShuffle(false)
        }

        // At a shuffle boundary only Repeat All can advance to a different
        // recording. Pruning to the current recording removes that option.
        order.reset(queue: Array(songs.prefix(2)), current: songs[0], shuffled: true)
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(!order.canAdvanceAutomatically(loop: .off))
        assert(!order.canAdvanceAutomatically(loop: .one))
        assert(order.canAdvanceAutomatically(loop: .all))
        order.retainAvailable(Set([songs[1]]))
        assert(!order.canAdvanceAutomatically(loop: .all))

        // A single shuffled recording repeats without creating a pending cycle.
        order.reset(queue: [songs[0]], current: songs[0], shuffled: true)
        for _ in 0..<100 {
            assert(order.next(automatic: false, loop: .off) == songs[0])
            assert(order.next(automatic: true, loop: .all) == songs[0])
            assert(order.next(automatic: true, loop: .off) == nil)
            assert(order.upcomingIDs(limit: 10, loop: .all).isEmpty)
            assert(order.upcomingIDs(limit: Int.max, loop: .all).isEmpty)
            assert(order.upcomingIDs(limit: 1, loop: .off).isEmpty)
            assert(!order.canAdvanceAutomatically(loop: .all))
        }

        // At a Repeat All shuffle boundary, expose eligible next-cycle candidates.
        order.reset(queue: [songs[0], songs[1]], current: songs[0], shuffled: true)
        assert(order.next(automatic: true, loop: .off) == songs[1])
        assert(order.upcomingIDs(limit: 1, loop: .off).isEmpty)
        assert(order.upcomingIDs(limit: 1, loop: .all) == [songs[0]])
        assert(order.next(automatic: true, loop: .all) == songs[0])

        // Bounded boundary previews must agree with the full cycle and actual advancement.
        order.reset(queue: Array(libraryQueue.prefix(512)), current: libraryQueue[0], shuffled: true)
        while order.next(automatic: true, loop: .off) != nil {}
        let fullBoundary = order.upcomingIDs(limit: Int.max, loop: .all)
        assert(fullBoundary.count == 511)
        for limit in [1, 3, 20, 512] {
            assert(order.upcomingIDs(limit: limit, loop: .all) == Array(fullBoundary.prefix(limit)))
        }
        assert(order.next(automatic: true, loop: .all) == fullBoundary.first)

        // Repeat All must preview the exact next shuffled cycle, not source order.
        order.reset(queue: songs, current: songs[0], shuffled: true)
        for _ in 1..<songs.count { _ = order.next(automatic: true, loop: .off) }
        let boundary = order.currentID!
        let removed = songs.first { $0 != boundary }!
        order.retainAvailable(Set(songs.filter { $0 != removed }))
        let preview = order.upcomingIDs(limit: 10, loop: .all)
        assert(preview.count == songs.count - 2)
        assert(!preview.contains(boundary) && !preview.contains(removed))
        assert(order.upcomingIDs(limit: 10, loop: .off).isEmpty)
        for expected in preview {
            assert(order.next(automatic: true, loop: .all) == expected)
        }
        assert(order.next(automatic: true, loop: .off) == nil)

        // Removing and explicitly re-adding a recording must not duplicate it in the next cycle.
        for removeFromCatalog in [false, true] {
            order.reset(queue: songs, current: songs[0], shuffled: true)
            if removeFromCatalog {
                order.retainAvailable(Set(songs.filter { $0 != songs[1] }))
            } else {
                assert(order.removeUpcoming(songs[1]))
            }
            order.select(songs[1])
            while order.next(automatic: true, loop: .off) != nil {}
            let nextCycle = order.upcomingIDs(limit: 20, loop: .all)
            assert(nextCycle.count == songs.count - 1)
            assert(Set(nextCycle).count == nextCycle.count)
            assert(!nextCycle.contains(order.currentID!))
            for expected in nextCycle {
                assert(order.next(automatic: true, loop: .all) == expected)
            }
            assert(order.next(automatic: true, loop: .off) == nil)
        }

        // Recover a deleted current recording, then explicitly re-add it.
        order.reset(queue: Array(songs.prefix(3)), current: songs[0], shuffled: true)
        order.retainAvailable(Set([songs[1], songs[2]]))
        assert(order.next(automatic: true, loop: .off) != nil)
        assert(!order.queueIDs.contains(songs[0]))
        order.select(songs[0])
        while order.next(automatic: true, loop: .off) != nil {}
        let recoveredCycle = order.upcomingIDs(limit: 10, loop: .all)
        assert(recoveredCycle.count == 2)
        assert(Set(recoveredCycle).count == 2)
        assert(!recoveredCycle.contains(order.currentID!))
        for expected in recoveredCycle {
            assert(order.next(automatic: true, loop: .all) == expected)
        }
        assert(order.next(automatic: true, loop: .off) == nil)

        // Sequential explicit selections must retain positional Back semantics.
        order.reset(queue: Array(songs.prefix(3)), current: songs[0], shuffled: false)
        for _ in 0..<100 {
            order.select(songs[2])
            order.select(songs[0])
        }
        order.select(songs[2])
        assert(order.previous(loop: .off) == songs[1])
        order.setShuffle(true)
        assert(order.previous(loop: .off) == songs[1])

        print("PASS PlaybackOrder: shuffle exhaustion, previews, history, repeat, manual controls, pruning, single-song")
    }
}
