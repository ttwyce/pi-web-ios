package io.github.agegr.piweb

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject

/**
 * Chromium freezes a page that was hidden for 5 minutes: its connections stay, but its scripts, which
 * would tell of a session, do not run. Shown for a moment, it has another 5 minutes.
 */
class PageView(context: Context) : WebView(context) {
    fun stir() {
        super.onWindowVisibilityChanged(VISIBLE)
        // Later: the two at once come to nothing.
        postDelayed({ super.onWindowVisibilityChanged(windowVisibility) }, 1_000)
    }
}

/**
 * Pi Web's notifications. WebView has none, so its pages get a `Notification` like a browser's,
 * which has the app show them: when, for which session and in what words stays the page's.
 */
object Notices {
    private const val CHANNEL = "sessions"

    /** What a tapped notification leads to. */
    class Tap(val computer: String, val tag: String, val path: String)

    fun attach(view: WebView, computer: Pairing) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) || !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        val context = view.context.applicationContext
        val origin = setOf(computer.origin)
        WebViewCompat.addWebMessageListener(view, "piWebNotices", origin) { _, message, _, main, _ ->
            val said = message.data?.let { runCatching { JSONObject(it) }.getOrNull() }
            if (main && said != null) handle(context, computer, said)
        }
        WebViewCompat.addDocumentStartJavaScript(view, NOTIFICATION, origin)
    }

    private fun handle(context: Context, computer: Pairing, said: JSONObject) {
        val manager = context.getSystemService(NotificationManager::class.java)
        val tag = said.getString("tag")
        val name = "${computer.id} $tag"
        if (said.optBoolean("close")) return manager.cancel(name, 2)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, context.getString(R.string.notices), NotificationManager.IMPORTANCE_HIGH))
        val open = Intent(MainActivity.NOTICE, Uri.fromParts("notice", name, null), context, MainActivity::class.java)
            .putExtra(MainActivity.COMPUTER, computer.id).putExtra("tag", tag).putExtra("path", said.optString("path"))
        val body = said.optString("body")
        manager.notify(name, 2, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_notification).setColor(context.getColor(R.color.accent))
            .setContentTitle(said.optString("title")).setContentText(body).setStyle(Notification.BigTextStyle().bigText(body))
            .apply { if (Computers.all.size > 1) setSubText(computer.name) }
            .setOnlyAlertOnce(!said.optBoolean("renotify"))
            .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            // Alone in its group: Android would fold four into one, which opens the app and no session.
            .setGroup(name).setAutoCancel(true).build())
    }

    /** The page is to take itself for hidden, also while `stir()` shows it: it tells nothing to someone who looks at it. */
    fun away(view: WebView, now: Boolean) = view.evaluateJavascript("window.piWebAway?.($now)", null)

    fun tap(intent: Intent): Tap? {
        val path = intent.getStringExtra("path").orEmpty()
        return Tap(intent.getStringExtra(MainActivity.COMPUTER) ?: return null, intent.getStringExtra("tag").orEmpty(), if (path.startsWith("/?")) path else "/")
    }

    /** The page that showed it opens the session itself; one loaded since then goes to its address. */
    fun open(view: WebView, computer: Pairing, tap: Tap) =
        view.evaluateJavascript("window.Notification?.piWebTapped?.(${JSONObject.quote(tap.tag)}) === true") { if (it != "true") view.loadUrl(computer.origin + tap.path) }

    private const val NOTIFICATION = """
        if (window === top) {
            let away = false;
            for (const [name, hidden] of [["visibilityState", "hidden"], ["hidden", true]]) {
                const { get } = Object.getOwnPropertyDescriptor(Document.prototype, name);
                Object.defineProperty(document, name, { configurable: true, get: () => away ? hidden : get.call(document) });
            }
            window.piWebAway = (now) => {
                if (away === now) return;
                away = now;
                document.dispatchEvent(new Event("visibilitychange", { bubbles: true }));
            };
        }
        if (window === top && !("Notification" in window)) {
            const app = window.piWebNotices, shown = new Map();
            let next = 1;
            window.Notification = class Notification extends EventTarget {
                static permission = "granted";
                static requestPermission(callback) { callback?.("granted"); return Promise.resolve("granted"); }
                static piWebTapped(tag) {
                    const one = shown.get(tag);
                    if (!one) return false;
                    const event = new Event("click");
                    one.onclick?.(event);
                    one.dispatchEvent(event);
                    return true;
                }
                onclick = null;
                constructor(title, { body = "", tag, renotify = false, data } = {}) {
                    super();
                    Object.assign(this, { title: String(title), body: String(body), tag: String(tag || ""), data });
                    this.id = this.tag || "untagged-" + next++;
                    shown.set(this.id, this);
                    app.postMessage(JSON.stringify({ tag: this.id, title: this.title, body: this.body, renotify, path: data?.url }));
                }
                close() {
                    if (shown.get(this.id) !== this) return;
                    shown.delete(this.id);
                    app.postMessage(JSON.stringify({ tag: this.id, close: true }));
                }
            };
        }
    """
}
