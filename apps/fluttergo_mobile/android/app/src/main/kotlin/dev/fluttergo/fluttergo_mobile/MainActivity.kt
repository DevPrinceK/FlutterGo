package dev.fluttergo.fluttergo_mobile

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun getInitialRoute(): String {
        return intent?.data?.toString() ?: super.getInitialRoute() ?: "/"
    }
}
