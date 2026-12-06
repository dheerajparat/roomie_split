package com.roomiesplit.roomie_split

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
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
                pendingInitialItems = extracted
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
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    private fun extractSharedItems(intent: Intent?): List<Map<String, Any?>> {
        if (intent == null) return emptyList()
        val action = intent.action ?: return emptyList()
        val items = mutableListOf<Map<String, Any?>>()

        when (action) {
            Intent.ACTION_SEND -> {
                val mimeType = intent.type ?: ""
                val streamUri = getParcelableUri(intent, Intent.EXTRA_STREAM)
                if (streamUri != null) {
                    copyUriToCache(streamUri, mimeType)?.let { items.add(it) }
                } else {
                    val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!sharedText.isNullOrBlank()) {
                        items.add(
                            mapOf(
                                "kind" to "text",
                                "text" to sharedText,
                                "mimeType" to (mimeType.ifBlank { "text/plain" }),
                            )
                        )
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val mimeType = intent.type ?: ""
                val uris = getParcelableUriList(intent, Intent.EXTRA_STREAM)
                for (uri in uris) {
                    copyUriToCache(uri, mimeType)?.let { items.add(it) }
                }
            }
        }
        return items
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

    private fun copyUriToCache(uri: Uri, fallbackMime: String): Map<String, Any?>? {
        return try {
            val resolvedMime = contentResolver.getType(uri) ?: fallbackMime
            var displayName = queryDisplayName(uri)
            if (displayName.isNullOrBlank()) {
                val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolvedMime)
                    ?: if (resolvedMime.contains("pdf")) "pdf" else "jpg"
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

            val isPdf = resolvedMime.lowercase().contains("pdf") ||
                safeName.lowercase().endsWith(".pdf")

            mapOf(
                "kind" to if (isPdf) "pdf" else "image",
                "filePath" to outFile.absolutePath,
                "fileName" to displayName,
                "mimeType" to resolvedMime,
                "sizeBytes" to outFile.length(),
            )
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
