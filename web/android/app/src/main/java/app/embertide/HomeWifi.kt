package app.embertide

/** Is the phone on the home Wi-Fi? Pure, so it can be tested. */
object HomeWifi {
    /**
     * @param connected Wi-Fi is connected to something
     * @param ssid the network's name; Android hides it ("<unknown ssid>") when Location is off, or in the background
     *  when location is only allowed while the app is open
     * @param saved the home network's name (null: not learned yet, so the first one seen is home)
     * @return null when it can't tell: a hidden name must never count as "away from home"
     */
    fun isHome(connected: Boolean, ssid: String?, saved: String?): Boolean? {
        if (ssid.isNullOrBlank() || ssid == "<unknown ssid>") return if (connected) null else false
        return saved == null || ssid == saved
    }
}
