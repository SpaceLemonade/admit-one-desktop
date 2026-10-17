package com.spacelemonade.admitone

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pip: MethodChannel? = null

    // What the player last said: whether leaving the app may shrink the film into a small window,
    // the picture's shape, and whether it is playing (for the window's play/pause button).
    private var pipAllowed = false
    private var aspect = Rational(16, 9)
    private var playing = true

    // For telling a closed small window from one opened back into the app (see below).
    private var stopped = false
    private var leftPipAt = 0L

    // The small window's buttons come back as broadcasts. Before Android 13 a receiver registered
    // here can't be closed to other apps, so each button also carries this run's secret, which
    // only the system (holding our PendingIntents) has: anything else sending the action is ignored.
    private val secret = java.util.UUID.randomUUID().toString()

    private val actions = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.getStringExtra(EXTRA_SECRET) != secret) return
            pip?.invokeMethod("action", intent.getStringExtra(EXTRA_ACTION))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // The player keeps the screen on while a film plays.
        MethodChannel(messenger, "admitone/screen").setMethodCallHandler { call, result ->
            when (call.method) {
                "keepOn" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // Picture in picture: the player says when it is allowed and how the picture is shaped;
        // the window's buttons and its opening and closing are reported back.
        pip = MethodChannel(messenger, "admitone/pip").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "supported" -> result.success(packageManager.hasSystemFeature("android.software.picture_in_picture"))
                    "update" -> {
                        pipAllowed = call.argument<Boolean>("allowed") ?: false
                        val w = call.argument<Int>("width") ?: 16
                        val h = call.argument<Int>("height") ?: 9
                        if (w > 0 && h > 0) aspect = clampAspect(w, h)
                        playing = call.argument<Boolean>("playing") ?: true
                        applyParams()
                        result.success(null)
                    }
                    "enter" -> result.success(enterPip())
                    else -> result.notImplemented()
                }
            }
        }
        val filter = IntentFilter(ACTION_PIP)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(actions, filter, Context.RECEIVER_NOT_EXPORTED)
        else @Suppress("UnspecifiedRegisterReceiverFlag") registerReceiver(actions, filter)
    }

    override fun onDestroy() {
        try { unregisterReceiver(actions) } catch (_: IllegalArgumentException) {}
        super.onDestroy()
    }

    // The system takes 2.39:1 at most either way.
    private fun clampAspect(w: Int, h: Int): Rational {
        val r = w.toDouble() / h
        return when {
            r > 2.39 -> Rational(239, 100)
            r < 1 / 2.39 -> Rational(100, 239)
            else -> Rational(w, h)
        }
    }

    private fun action(name: String, icon: Int, title: String, code: Int): RemoteAction {
        val intent = Intent(ACTION_PIP).setPackage(packageName).putExtra(EXTRA_ACTION, name).putExtra(EXTRA_SECRET, secret)
        val pending = PendingIntent.getBroadcast(this, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return RemoteAction(Icon.createWithResource(this, icon), title, title, pending)
    }

    private fun params(): PictureInPictureParams {
        val b = PictureInPictureParams.Builder()
            .setAspectRatio(aspect)
            .setActions(listOf(
                action("back", android.R.drawable.ic_media_rew, "Back 10 seconds", 1),
                if (playing) action("pause", android.R.drawable.ic_media_pause, "Pause", 2)
                else action("play", android.R.drawable.ic_media_play, "Play", 2),
                action("forward", android.R.drawable.ic_media_ff, "Forward 10 seconds", 3),
            ))
        if (Build.VERSION.SDK_INT >= 31) {
            // Android 12 and later shrink the film straight from the home gesture, smoothly
            b.setAutoEnterEnabled(pipAllowed).setSeamlessResizeEnabled(true)
        }
        return b.build()
    }

    private fun applyParams() {
        try { setPictureInPictureParams(params()) } catch (_: IllegalStateException) {}
    }

    private fun enterPip(): Boolean = try {
        enterPictureInPictureMode(params())
    } catch (_: IllegalStateException) {
        false
    }

    // Before Android 12: going home while allowed enters the small window by hand.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipAllowed && Build.VERSION.SDK_INT < 31) enterPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        // Leaving the small window either opens the app again or, when it was swiped away or
        // closed, stops the activity: the film should then end. Android reports the stop just
        // before or just after this, depending on the version, so both orders are covered.
        if (!isInPictureInPictureMode) leftPipAt = SystemClock.elapsedRealtime()
        pip?.invokeMethod("changed", mapOf("inPip" to isInPictureInPictureMode))
        if (!isInPictureInPictureMode && stopped) closedPip()
    }

    override fun onStart() {
        super.onStart()
        stopped = false
    }

    override fun onResume() {
        super.onResume()
        leftPipAt = 0L // opened back into the app: not a close
    }

    override fun onStop() {
        super.onStop()
        stopped = true
        if (leftPipAt != 0L && SystemClock.elapsedRealtime() - leftPipAt < 1000) closedPip()
    }

    private fun closedPip() {
        leftPipAt = 0L
        pip?.invokeMethod("closed", null)
    }

    companion object {
        private const val ACTION_PIP = "com.spacelemonade.admitone.PIP_ACTION"
        private const val EXTRA_ACTION = "action"
        private const val EXTRA_SECRET = "secret"
    }
}
