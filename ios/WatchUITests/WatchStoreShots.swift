import XCTest

/// The watch's pictures for the App Store, of a made-up household: not a test of anything, and only run when asked for
/// by name (`[only:WatchStoreShots]`). The ones of the largest watch are the ones to use.
final class WatchStoreShots: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
        Bed.names("Alex", "Sam")
    }

    override func tearDown() {
        Bed.clean()
        Bed.names("Left", "Right")
    }

    func testPictures() {
        Bed.jump("22:20", left: false, right: false)
        Bed.until("the evening") { Bed.state("p1") == "waiting" }
        var app = watch()
        says(app, "watch-name", "label == 'Alex'", timeout: 120)
        says(app, "watch-state", "label == 'Pre-conditioning'")
        Thread.sleep(forTimeInterval: 2)
        shot("store-1-evening")
        nextPage(app)
        tap(app, "watch-flash-hot")
        says(app, "watch-flash-label", "label == 'Hot flash · 15 min'")
        Thread.sleep(forTimeInterval: 1)
        shot("store-2-hot-flash")
        tap(app, "watch-flash-stop")
        says(app, "watch-flash-hot", "label == 'Hot flash'")
        Thread.sleep(forTimeInterval: 4)                       // "Flash stopped" has gone
        shot("store-3-flashes")
        nextPage(app)
        says(app, "watch-partner-name", "label == 'Sam'")
        shot("store-4-other-side")
        app.terminate()

        Bed.asleep(from: "23:00")
        app = watch()
        says(app, "watch-bed-temp", "label MATCHES '[0-9]+°'", timeout: 120)
        Thread.sleep(forTimeInterval: 2)
        shot("store-5-in-bed")
    }
}
