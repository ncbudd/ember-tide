package app.embertide

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeWifiTest {
    @Test fun aHiddenNameIsNotAway() {
        assertNull(HomeWifi.isHome(true, "<unknown ssid>", "Home"))
        assertNull(HomeWifi.isHome(true, null, "Home"))
        assertNull(HomeWifi.isHome(true, "<unknown ssid>", null))      // and is never learned as the home network
    }

    @Test fun noWifiOrAnotherNetworkIsNotHome() {
        assertEquals(false, HomeWifi.isHome(false, "<unknown ssid>", "Home"))
        assertFalse(HomeWifi.isHome(true, "Cafe", "Home")!!)
    }

    @Test fun theSavedOrFirstNetworkIsHome() {
        assertTrue(HomeWifi.isHome(true, "Home", "Home")!!)
        assertTrue(HomeWifi.isHome(true, "Home", null)!!)
    }
}
