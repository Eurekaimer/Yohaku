package org.mewx.wenku8_flutter

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Keep the launcher component separate from the reader's task in Recents. */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            startActivity(Intent(this, ReaderActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
        } finally {
            // Theme.NoDisplay requires completion before onResume.
            finish()
        }
    }
}
