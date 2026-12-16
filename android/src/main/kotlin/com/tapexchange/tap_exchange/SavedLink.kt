package com.tapexchange.tap_exchange

import android.content.Context

/** The link this phone offers while the app is closed. */
internal object SavedLink {
    private const val KEY = "link_when_closed"

    private fun store(context: Context) =
        context.getSharedPreferences("tap_exchange", Context.MODE_PRIVATE)

    fun get(context: Context): String? = store(context).getString(KEY, null)

    fun set(context: Context, url: String?) = store(context).edit().putString(KEY, url).apply()
}
