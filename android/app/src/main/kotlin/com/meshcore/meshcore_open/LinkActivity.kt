package com.meshcore.meshcore_open

import android.app.Activity
import android.content.Intent
import android.os.Bundle

// Receives meshcore:// links and passes them to the app's own task. An app may
// open a link inside its task; a second MainActivity there would take the
// cached Flutter engine away from the first one.
class LinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val link = intent?.data
        if (savedInstanceState == null && link?.scheme.equals("meshcore", ignoreCase = true)) {
            startActivity(
                Intent(Intent.ACTION_VIEW, link, this, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                ),
            )
        }
        finish()
    }
}
