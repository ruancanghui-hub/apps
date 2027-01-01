package example.promotion

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.Toast
import androidx.browser.customtabs.CustomTabsIntent

/** Bind to the game's menu or the utility's home screen after creating its views.
 * The fixed Android entry is copied from the Mac. Do not pass a caller's intent URI.
 */
fun Activity.bindMoreWorks(button: View, entry: String) {
    val url = Uri.parse(entry)
    val expected = Regex("s=[a-z0-9-]{1,64}&c=android-main&p=(menu|home|profile)")
    if (url.scheme != "https" || url.host.isNullOrEmpty() || url.userInfo != null ||
        url.query != null || url.path?.endsWith("/v1/") != true ||
        !expected.matches(url.encodedFragment.orEmpty())
    ) {
        button.visibility = View.GONE
        button.setOnClickListener(null)
        return
    }
    button.visibility = View.VISIBLE
    button.setOnClickListener {
        val tab = CustomTabsIntent.Builder().setShowTitle(true).build()
        if (!tryOpen { tab.launchUrl(this, url) } &&
            !tryOpen { startActivity(Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE)) }
        ) {
            Toast.makeText(this, "当前设备无法打开作品页", Toast.LENGTH_SHORT).show()
        }
    }
}

private inline fun tryOpen(launch: () -> Unit): Boolean = try {
    launch()
    true
} catch (_: ActivityNotFoundException) {
    false
} catch (_: SecurityException) {
    false
}
