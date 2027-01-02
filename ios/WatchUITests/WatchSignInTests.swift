import XCTest

/// Page 1 while there is no bed to show, and how the watch gets signed in and out. The watch has no sign-in screen:
/// the phone app hands it a watch key (here the test does what the phone would do).
final class WatchSignInTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        Bed.reachable()
        Bed.clean()
    }

    func testNotSignedIn() {
        let app = watch(handed: nil)
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 120)
        says(app, "watch-standin-body", "label == 'Open Ember & Tide on your phone. It hands your bed to this watch by itself.'")
        XCTAssertFalse(any(app, "watch-try-again").exists)
        shot("w01-not-signed-in")
        nextPage(app)
        says(app, "watch-flash-title", "label == 'Hot and cold flash'")
        says(app, "watch-flash-needs-bed", "label == 'Needs your bed. See the first page.'")
        shot("w02-not-signed-in-flashes")
        // no page for the other side: the next one is the last
        nextPage(app)
        says(app, "watch-settings-title", "label == 'Settings'")
        says(app, "watch-signed-in", "label == 'Not signed in'")
        says(app, "watch-sign-in-hint", "label == 'Sign in on your phone. Open Ember & Tide there and this watch follows.'")
        says(app, "watch-version", "label BEGINSWITH 'Version '")
        XCTAssertFalse(any(app, "watch-host").exists)
        shot("w03-not-signed-in-settings")
    }

    func testLoading() {
        Bed.jump("12:30", left: false, right: false)
        let app = watch([], ["ET_WATCH_SLOW": "6"])
        says(app, "watch-standin-title", "label == 'Ember & Tide'", timeout: 120)
        says(app, "watch-standin-body", "label == 'Loading…'")
        shot("w04-loading")
        says(app, "watch-name", "label == 'Left'", timeout: 60)
    }

    /// The phone hands the watch its key while the app is open, and later takes it back (it signed out).
    func testThePhoneHandsOverAndTakesBack() {
        Bed.jump("12:30", left: false, right: false)
        let app = watch(["--et-watch-later"], ["ET_WATCH_SIGN_OUT_AFTER": "25"])
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 120)
        shot("w05-before-the-phone-hands-over")
        says(app, "watch-name", "label == 'Left'", timeout: 60)
        says(app, "watch-state", "label == 'Not in bed yet'")
        shot("w06-handed-over")
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 60)
        says(app, "watch-standin-body", "label BEGINSWITH 'Open Ember & Tide on your phone.'")
        shot("w07-taken-back")
    }

    /// The phone signs out (or its watch key is revoked in Settings): the key stops working, and the watch says so.
    func testSignedOutWhenThePhoneSignsOut() {
        Bed.jump("12:30", left: false, right: false)
        let phone = WatchServer.signIn()
        let key = WatchServer.watchKey(phone)
        let app = watch(handed: (WatchServer.url, key, WatchServer.me))
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        WatchServer.signOut(phone)
        // seen at the next look at the bed (every 30 seconds)
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 75)
        says(app, "watch-standin-body", "label == 'This watch was signed out. Open Ember & Tide on your phone to sign it in again.'")
        shot("w08-signed-out")
        nextPage(app)
        nextPage(app)
        says(app, "watch-signed-in", "label == 'Not signed in'")
        says(app, "watch-host", "label == '127.0.0.1'")
        XCTAssertTrue(any(app, "watch-sign-in-hint").exists)
        shot("w09-signed-out-settings")
    }

    func testAnAccountWithoutASide() {
        let app = watch(handed: (WatchServer.url, WatchServer.key, "p9"))
        says(app, "watch-standin-title", "label == 'No side found'", timeout: 120)
        says(app, "watch-standin-body", "label == 'This account has no side of the bed.'")
        XCTAssertFalse(any(app, "watch-try-again").exists)
        shot("w10-no-side")
    }

    func testOutOfReach() {
        // nothing listens there
        let app = watch(handed: ("http://127.0.0.1:9", WatchServer.key, WatchServer.me))
        says(app, "watch-standin-title", "label == \"Can't reach your bed right now\"", timeout: 120)
        says(app, "watch-standin-body", "label == 'Check that your phone or Wi-Fi can reach your server.'")
        shot("w11-out-of-reach")
        tap(app, "watch-try-again")
        says(app, "watch-standin-title", "label == \"Can't reach your bed right now\"")
        nextPage(app)
        says(app, "watch-flash-needs-bed", "label == 'Needs your bed. See the first page.'")
        nextPage(app)
        says(app, "watch-signed-in", "label == 'Signed in'")
        says(app, "watch-host", "label == '127.0.0.1'")
        XCTAssertFalse(any(app, "watch-sign-in-hint").exists)
        shot("w12-out-of-reach-settings")
    }

    /// The longest of these pages with the largest text: the button is there, further down if need be.
    func testOutOfReachInLargeText() {
        let app = watch(handed: ("http://127.0.0.1:9", WatchServer.key, WatchServer.me), [], ["ET_WATCH_TEXT": "accessibility3"])
        says(app, "watch-standin-title", "label == \"Can't reach your bed right now\"", timeout: 120)
        shot("w16-out-of-reach-large-text")
        let again = any(app, "watch-try-again")
        if !again.isHittable { app.swipeUp() }
        shot("w17-out-of-reach-large-text-below")
        tap(app, "watch-try-again")
        says(app, "watch-standin-title", "label == \"Can't reach your bed right now\"")
    }

    /// The server goes away while the bed is on the screen: what was shown stays, with a line that says so.
    func testOutOfReachWithTheBedOnTheScreen() {
        Bed.jump("12:30", left: false, right: false)
        let app = watch([], ["ET_WATCH_OFFLINE_AFTER": "1"])
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        tap(app, "watch-power")
        says(app, "watch-info", "label == \"Couldn't reach it\"")
        shot("w13-could-not-reach-it")
        says(app, "watch-info", "label BEGINSWITH \"Can't reach your bed right now · updated \"")
        says(app, "watch-state", "label == 'Not in bed yet'")
        shot("w14-out-of-reach-with-the-bed")
        nextPage(app)
        nextPage(app)
        nextPage(app)
        says(app, "watch-signed-in", "label == 'Signed in as Left'")
        XCTAssertEqual(Bed.state("p1"), "day", "nothing reached the server")
    }

    /// What the phone handed over is kept in the watch's Keychain: still there after the app was closed.
    func testStaysSignedInAfterARestart() {
        Bed.jump("12:30", left: false, right: false)
        var app = watch(["--et-watch-keychain"])
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        app.terminate()
        // started again with nothing handed over
        app = watch(handed: nil, ["--et-watch-keychain"])
        says(app, "watch-name", "label == 'Left'", timeout: 120)
        shot("w15-still-signed-in-after-a-restart")
        app.terminate()
        app = watch(handed: nil, ["--et-watch-keychain", "--et-watch-forget"])
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 120)
        app.terminate()
        app = watch(handed: nil, ["--et-watch-keychain"])
        says(app, "watch-standin-title", "label == 'Sign in on your phone'", timeout: 120)
    }
}
