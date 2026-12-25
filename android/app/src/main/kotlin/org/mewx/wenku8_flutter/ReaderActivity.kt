package org.mewx.wenku8_flutter

import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Stable Flutter host activity for Yohaku. */
class ReaderActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { it.remove() }
        }
        ReaderWindowLayout.apply(window)
    }

    override fun onPause() {
        (flutterEngine?.plugins?.get(ReaderControlsPlugin::class.java) as? ReaderControlsPlugin)?.suspend()
        super.onPause()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        (flutterEngine?.plugins?.get(ReaderControlsPlugin::class.java) as? ReaderControlsPlugin)?.dispatch(event) == true ||
            super.dispatchKeyEvent(event)

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            ReaderWindowLayout.apply(window)
            window.decorView.requestApplyInsets()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        ReaderWindowLayout.apply(window)
        window.decorView.requestApplyInsets()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        attachWenkuEnginePlugins(flutterEngine)
    }
}
