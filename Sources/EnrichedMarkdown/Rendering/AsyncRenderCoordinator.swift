import Foundation
import UIKit
import os

final class AsyncRenderCoordinator {
    var blockAsyncRender = false

    let queue: DispatchQueue
    /// Runs work that follows a render, such as the render that Copy as Markdown reads, so it never
    /// holds up the next render on `queue`.
    let followUpQueue: DispatchQueue
    /// The newest schedule's id; a render checks it before starting, so one
    /// superseded while queued is skipped rather than rendered and dropped.
    private let latestRenderId = OSAllocatedUnfairLock<UInt>(initialState: 0)
    /// How many renders have been scheduled. `invalidate()` leaves it, because a dropped render
    /// leaves the shown text, and so the work that follows it, in place.
    private let scheduledRenders = OSAllocatedUnfairLock<UInt>(initialState: 0)

    init(queueLabel: String = "com.swmansion.enriched.markdown.render") {
        queue = DispatchQueue(label: queueLabel)
        followUpQueue = DispatchQueue(label: queueLabel + ".follow-up", qos: .utility)
    }

    func scheduleRender(
        _ render: @escaping () -> NSAttributedString?,
        apply: @escaping (NSAttributedString) -> Void
    ) {
        if blockAsyncRender {
            return
        }

        let renderId = latestRenderId.withLock { id -> UInt in
            id += 1
            return id
        }
        scheduledRenders.withLock { $0 += 1 }

        queue.async { [weak self] in
            guard let self, renderId == self.latestRenderId.withLock({ $0 }) else { return }
            guard let result = render() else { return }

            DispatchQueue.main.async {
                guard renderId == self.latestRenderId.withLock({ $0 }) else { return }
                apply(result)
            }
        }
    }

    /// Runs `work` on `followUpQueue` unless a render is scheduled before it starts.
    func scheduleFollowUp(_ work: @escaping () -> Void) {
        let scheduled = scheduledRenders.withLock { $0 }
        followUpQueue.async { [weak self] in
            guard let self, scheduled == self.scheduledRenders.withLock({ $0 }) else { return }
            work()
        }
    }

    func invalidate() {
        latestRenderId.withLock { $0 += 1 }
    }
}
