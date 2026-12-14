package com.roomiesplit.roomie_split

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.roomiesplit.roomie_split/share"
        private const val EVENT_CHANNEL = "com.roomiesplit.roomie_split/share_events"
        private const val UPDATER_CHANNEL = "com.roomiesplit.roomie_split/app_updater"
    }

    private var eventSink: EventChannel.EventSink? = null
    private var pendingInitialItems: List<Map<String, Any?>> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val extracted = extractSharedItems(intent)
        if (extracted.isNotEmpty()) {
            pendingInitialItems = extracted
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val extracted = extractSharedItems(intent)
        if (extracted.isNotEmpty()) {
            if (eventSink != null) {
                eventSink?.success(extracted)
            } else {
                pendingInitialItems = pendingInitialItems + extracted
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialSharedItems" -> {
                        val items = pendingInitialItems
                        pendingInitialItems = emptyList()
                        result.success(items)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    if (pendingInitialItems.isNotEmpty()) {
                        val items = pendingInitialItems
                        pendingInitialItems = emptyList()
                        events?.success(items)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppInfo" -> {
                        try {
                            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0),
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pkgInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pkgInfo.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                    "versionCode" to versionCode,
                                    "cacheDir" to cacheDir.absolutePath,
                                )
                            )
                        } catch (e: Exception) {
                            result.error("APP_INFO_ERROR", e.message, null)
                        }
                    }
                    "canRequestPackageInstalls" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val settingsIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(settingsIntent)
                        }
                        result.success(true)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is required", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(path)
                        if (!apkFile.exists()) {
                            result.error("FILE_NOT_FOUND", "Downloaded APK file was not found", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            result.success(mapOf("started" to false, "needsPermission" to true))
                            return@setMethodCallHandler
                        }
                        try {
                            val apkUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile,
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(installIntent)
                            result.success(mapOf("started" to true, "needsPermission" to false))
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun extractSharedItems(intent: Intent?): List<Map<String, Any?>> {
        if (intent == null) return emptyList()
        val action = intent.action ?: return emptyList()
        val items = mutableListOf<Map<String, Any?>>()

        when (action) {
            Intent.ACTION_SEND -> {
                val mimeType = intent.type ?: ""
                val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                val streamUri = getParcelableUri(intent, Intent.EXTRA_STREAM)
                    ?: getClipDataUris(intent).firstOrNull()
                if (streamUri != null) {
                    copyUriToCache(streamUri, mimeType, sharedText)?.let { items.add(it) }
                } else if (!sharedText.isNullOrBlank()) {
                    items.add(
                        mapOf(
                            "kind" to "text",
                            "text" to sharedText,
                            "mimeType" to (mimeType.ifBlank { "text/plain" }),
                        )
                    )
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val mimeType = intent.type ?: ""
                val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                val uris = getParcelableUriList(intent, Intent.EXTRA_STREAM)
                    .ifEmpty { getClipDataUris(intent) }
                for (uri in uris) {
                    copyUriToCache(uri, mimeType, sharedText)?.let { items.add(it) }
                }
            }
        }
        return items
    }

    private fun getClipDataUris(intent: Intent): List<Uri> {
        val clip = intent.clipData ?: return emptyList()
        val uris = mutableListOf<Uri>()
        for (i in 0 until clip.itemCount) {
            clip.getItemAt(i)?.uri?.let { uris.add(it) }
        }
        return uris
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUri(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUriList(intent: Intent, key: String): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, Uri::class.java) ?: emptyList()
        } else {
            intent.getParcelableArrayListExtra<Uri>(key) ?: emptyList()
        }
    }

    private fun copyUriToCache(
        uri: Uri,
        fallbackMime: String,
        captionText: String? = null
    ): Map<String, Any?>? {
        return try {
            val rawMime = contentResolver.getType(uri) ?: fallbackMime
            val resolvedMime = if (rawMime.contains("*")) "" else rawMime
            var displayName = queryDisplayName(uri)
            if (displayName.isNullOrBlank()) {
                val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolvedMime)
                    ?: if (rawMime.contains("pdf", ignoreCase = true)) "pdf" else "jpg"
                displayName = "shared_${System.currentTimeMillis()}.$ext"
            }
            val safeName = displayName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
            val shareDir = File(cacheDir, "shared_imports").apply { mkdirs() }
            val outFile = File(shareDir, "${System.currentTimeMillis()}_$safeName")

            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null

            val isPdf = rawMime.lowercase().contains("pdf") ||
                safeName.lowercase().endsWith(".pdf")

            val result = mutableMapOf<String, Any?>(
                "kind" to if (isPdf) "pdf" else "image",
                "filePath" to outFile.absolutePath,
                "fileName" to displayName,
                "mimeType" to resolvedMime.ifBlank { fallbackMime },
                "sizeBytes" to outFile.length(),
            )
            if (!captionText.isNullOrBlank()) {
                result["text"] = captionText
            }
            result
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) cursor.getString(idx) else null
                    } else {
                        null
                    }
                }
        } catch (_: Exception) {
            null
        }
    }
}
