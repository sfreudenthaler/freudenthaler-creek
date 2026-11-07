package com.sfreudenthaler.creek

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent

// CONTRACT (owner: ui agent). Navigation state, theme, Coil ImageLoader on app.http, startup load + EPG refresh.
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { }
    }
}
