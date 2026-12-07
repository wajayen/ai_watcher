package com.duanju.duanju_app

import io.flutter.embedding.android.FlutterActivity

class PackageSmokeActivity : FlutterActivity() {
    override fun getDartEntrypointArgs(): List<String> = listOf(
        "--android-package-smoke",
        intent.getStringExtra("watcherSmokeToken").orEmpty(),
        intent.getIntExtra("watcherSmokePort", 0).toString(),
    )
}
