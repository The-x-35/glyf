package com.arpit.glyf.ime

import org.json.JSONObject

/**
 * The Crypto app in the g menu (Arpit, 2026-12-13: one "Crypto" app holding
 * every crypto tool): Uniswap, Definitive and NEAR Intents (which sat in the
 * menu's top row until then), Send crypto (the wallet's Pay) and Buy
 * (Jupiter's swap). The app's Home switch and onboarding set `cryptoApp`;
 * off hides only this app: $ticker prices, the CoinGecko card and its Buy
 * and Sell stay. Pure, so CryptoAppTest pins the rows and the switch.
 */
object CryptoApp {

    /** One row of the Crypto panel. */
    sealed class Row(val id: String, val title: String) {
        /** A sponsor's own panel (SponsorPanel), as the menu's card opened it. */
        class Sponsor(val sponsor: SponsorMenu.Sponsor) : Row(sponsor.id, sponsor.title)
        /** The wallet's Send (PayPanelView), on its Crypto side. */
        object Send : Row("send", "Send crypto")
        /** Jupiter's swap on Solana (the keyboard's Buy panel). */
        object Buy : Row("buy", "Buy")
    }

    /** The panel's rows, in order. */
    val rows: List<Row> = SponsorMenu.sponsors.map { Row.Sponsor(it) } + listOf(Row.Send, Row.Buy)

    /** The Crypto app's switch; missing means on. */
    fun isOn(settings: JSONObject): Boolean = settings.optBoolean("cryptoApp", true)

    /** Whether the g menu and the strip show tool [id]: the Crypto app
     *  only while its switch is on, Share Glyf only while `shareGlyf` is
     *  (ShareGlyf), every other tool always. */
    fun toolShown(id: String, settings: JSONObject): Boolean = when (id) {
        "crypto" -> isOn(settings)
        ShareGlyf.TOOL -> ShareGlyf.isOn(settings)
        else -> true
    }
}
