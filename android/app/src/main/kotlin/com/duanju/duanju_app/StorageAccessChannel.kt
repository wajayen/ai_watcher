package com.duanju.duanju_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class StorageAccessChannel(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "duanju/storage")
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var pendingPath: String? = null
    private var attached = true
    private val pickerCode = 24181
    private val accessCode = 24182

    init {
        channel.setMethodCallHandler { call, result ->
            if (pending != null) {
                result.error("storage_busy", "請先完成目前的目錄選擇或授權", null)
            } else when (call.method) {
                "chooseDirectory" -> {
                    pending = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                        }
                        activity.startActivityForResult(intent, pickerCode)
                    } catch (_: Exception) {
                        fail("此裝置沒有資料夾選擇器，請改用輸入完整路徑")
                    }
                }
                "ensureAccess" -> {
                    val path = call.argument<String>("path")
                    if (path == null || !File(path).isAbsolute) {
                        result.error("storage_path", "請輸入本機資料夾的完整路徑", null)
                    } else {
                        pending = result
                        pendingPath = path
                        probe(path, true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun probe(path: String, request: Boolean) {
        executor.execute {
            val writable = DirectoryAccess.writable(path)
            main.post {
                if (!attached || pending == null) return@post
                if (writable || !request) complete(writable) else requestPermission()
            }
        }
    }

    private fun requestPermission() {
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                if (Environment.isExternalStorageManager()) { complete(false); return }
                val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${activity.packageName}"))
                if (intent.resolveActivity(activity.packageManager) != null) {
                    activity.startActivityForResult(intent, accessCode)
                } else {
                    activity.startActivityForResult(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION), accessCode)
                }
            } else if (activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                activity.requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE), accessCode)
            } else complete(false)
        } catch (_: Exception) {
            fail("無法開啟目錄授權設定，請選擇應用程式專用位置")
        }
    }

    fun activityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == accessCode) {
            pendingPath?.let { probe(it, false) }
            return true
        }
        if (requestCode != pickerCode) return false
        if (resultCode != Activity.RESULT_OK || data?.data == null) { complete(null); return true }
        try {
            val uri = data.data!!
            if (uri.authority != "com.android.externalstorage.documents") throw IllegalArgumentException()
            val identity = DocumentsContract.getTreeDocumentId(uri).split(':', limit = 2)
            val volume = identity[0]
            val base = if (volume.equals("primary", true)) {
                Environment.getExternalStorageDirectory()
            } else if (Build.VERSION.SDK_INT >= 30) {
                activity.getSystemService(StorageManager::class.java).storageVolumes.firstOrNull { it.uuid.equals(volume, true) }?.directory
            } else {
                activity.getExternalFilesDirs(null).filterNotNull().map { File(it.path.substringBefore("/Android/data/")) }.firstOrNull { it.name.equals(volume, true) }
            } ?: throw IllegalArgumentException()
            val root = base.canonicalFile
            val target = File(root, identity.getOrElse(1) { "" }).canonicalFile
            if (target != root && !target.path.startsWith(root.path + File.separator)) throw IllegalArgumentException()
            complete(target.path)
        } catch (_: Exception) {
            fail("請選擇本機儲存空間或 SD 卡資料夾；雲端及虛擬目錄不能作為下載路徑")
        }
        return true
    }

    fun permissionsResult(requestCode: Int): Boolean {
        if (requestCode != accessCode) return false
        pendingPath?.let { probe(it, false) }
        return true
    }

    private fun complete(value: Any?) {
        val result = pending
        pending = null
        pendingPath = null
        result?.success(value)
    }

    private fun fail(message: String) {
        val result = pending
        pending = null
        pendingPath = null
        result?.error("storage_access", message, null)
    }

    fun close() {
        attached = false
        fail("目錄操作已中止，請重試")
        channel.setMethodCallHandler(null)
        executor.shutdownNow()
    }
}
