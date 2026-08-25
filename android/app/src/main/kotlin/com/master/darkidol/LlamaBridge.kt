package com.master.darkidol

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.provider.DocumentsContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/**
 * Bridge between Flutter and llama.cpp native library
 */
class LlamaBridge(
    private val context: Context,
    flutterEngine: FlutterEngine
) : PluginRegistry.ActivityResultListener {
    companion object {
        private const val LLM_CHANNEL = "com.master.darkidol/llm"
        private const val LLM_STREAM_CHANNEL = "com.master.darkidol/llm_stream"
        private const val SETTINGS_CHANNEL = "com.master.darkidol/settings"
        private const val PERF_CHANNEL = "com.master.darkidol/perf"
        private const val PREFS_NAME = "darkidol_settings"
        private const val REQUEST_CODE_PICK_MODEL = 9001

        init {
            System.loadLibrary("llama_jni")
        }
    }

    // Pending result for file picker
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingDestPath: String? = null

    // Native methods
    private external fun nativeInit(
        modelPath: String,
        contextSize: Int,
        threads: Int,
        seed: Int,
        mmprojPath: String?
    ): Boolean

    private external fun nativeStartText(
        prompt: String,
        temperature: Float,
        topP: Float,
        repeatPenalty: Float,
        maxTokens: Int
    ): Boolean

    private external fun nativeStartVision(
        prompt: String,
        imagePath: String,
        temperature: Float,
        topP: Float,
        repeatPenalty: Float,
        maxTokens: Int
    ): Boolean

    private external fun nativeStop()
    private external fun nativeFree()

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isGenerating = AtomicBoolean(false)
    private var eventSink: EventChannel.EventSink? = null
    private val prefs: SharedPreferences = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    // Performance monitoring
    private var lastCpuTime: Long = 0
    private var lastAppCpuTime: Long = 0
    private var lastCpuMeasureTime: Long = 0

    init {
        setupLlmChannel(flutterEngine)
        setupStreamChannel(flutterEngine)
        setupSettingsChannel(flutterEngine)
        setupPerfChannel(flutterEngine)
    }

    private fun setupLlmChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LLM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "init" -> {
                        val modelPath = call.argument<String>("modelPath")!!
                        val contextSize = call.argument<Int>("contextSize")!!
                        val threads = call.argument<Int>("threads")!!
                        val seed = call.argument<Int>("seed") ?: -1
                        val mmprojPath = call.argument<String>("mmprojPath")

                        executor.execute {
                            try {
                                val success = nativeInit(modelPath, contextSize, threads, seed, mmprojPath)
                                mainHandler.post { result.success(success) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("INIT_ERROR", e.message, null) }
                            }
                        }
                    }

                    "startText" -> {
                        if (isGenerating.get()) {
                            result.error("BUSY", "Generation already in progress", null)
                            return@setMethodCallHandler
                        }

                        val prompt = call.argument<String>("prompt")!!
                        val temperature = call.argument<Double>("temperature")!!.toFloat()
                        val topP = call.argument<Double>("topP")!!.toFloat()
                        val repeatPenalty = call.argument<Double>("repeatPenalty")!!.toFloat()
                        val maxTokens = call.argument<Int>("maxTokens")!!

                        isGenerating.set(true)
                        executor.execute {
                            try {
                                nativeStartText(prompt, temperature, topP, repeatPenalty, maxTokens)
                            } catch (e: Exception) {
                                sendError(e.message ?: "Unknown error")
                            } finally {
                                isGenerating.set(false)
                            }
                        }
                        result.success(true)
                    }

                    "startVision" -> {
                        if (isGenerating.get()) {
                            result.error("BUSY", "Generation already in progress", null)
                            return@setMethodCallHandler
                        }

                        val prompt = call.argument<String>("prompt")!!
                        val imagePath = call.argument<String>("imagePath")!!
                        val temperature = call.argument<Double>("temperature")!!.toFloat()
                        val topP = call.argument<Double>("topP")!!.toFloat()
                        val repeatPenalty = call.argument<Double>("repeatPenalty")!!.toFloat()
                        val maxTokens = call.argument<Int>("maxTokens")!!

                        isGenerating.set(true)
                        executor.execute {
                            try {
                                nativeStartVision(prompt, imagePath, temperature, topP, repeatPenalty, maxTokens)
                            } catch (e: Exception) {
                                sendError(e.message ?: "Unknown error")
                            } finally {
                                isGenerating.set(false)
                            }
                        }
                        result.success(true)
                    }

                    "stop" -> {
                        executor.execute {
                            try {
                                nativeStop()
                                isGenerating.set(false)
                            } catch (e: Exception) {
                                // Ignore stop errors
                            }
                        }
                        result.success(true)
                    }

                    "free" -> {
                        executor.execute {
                            try {
                                nativeFree()
                            } catch (e: Exception) {
                                // Ignore free errors
                            }
                        }
                        result.success(true)
                    }

                    "pickAndCopyModel" -> {
                        val destDir = call.argument<String>("destDir")
                        if (destDir == null) {
                            result.error("INVALID_ARGS", "destDir is required", null)
                            return@setMethodCallHandler
                        }
                        
                        pendingPickResult = result
                        pendingDestPath = destDir
                        
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/octet-stream", "*/*"))
                        }
                        
                        try {
                            (context as? Activity)?.startActivityForResult(intent, REQUEST_CODE_PICK_MODEL)
                        } catch (e: Exception) {
                            pendingPickResult = null
                            pendingDestPath = null
                            result.error("PICKER_ERROR", e.message, null)
                        }
                    }

                    "getModelsDir" -> {
                        val modelsDir = File(context.filesDir, "models")
                        if (!modelsDir.exists()) {
                            modelsDir.mkdirs()
                        }
                        result.success(modelsDir.absolutePath)
                    }

                    "checkModelExists" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(File(path).exists())
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun setupStreamChannel(flutterEngine: FlutterEngine) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, LLM_STREAM_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    private fun setupSettingsChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SETTINGS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "loadSettings" -> {
                        val settings = mapOf(
                            "contextSize" to prefs.getInt("contextSize", 2048),
                            "threads" to prefs.getInt("threads", 6),
                            "temperature" to prefs.getFloat("temperature", 0.7f),
                            "topP" to prefs.getFloat("topP", 0.9f),
                            "repeatPenalty" to prefs.getFloat("repeatPenalty", 1.1f),
                            "maxTokens" to prefs.getInt("maxTokens", 1024),
                            "seed" to prefs.getInt("seed", -1),
                            "systemPrompt" to prefs.getString("systemPrompt", 
                                "You are a helpful assistant. Be direct and practical. When you provide code, include filenames."),
                            "visionEnabled" to prefs.getBoolean("visionEnabled", false),
                            "perfOverlayEnabled" to prefs.getBoolean("perfOverlayEnabled", false),
                            "showTokenMetrics" to prefs.getBoolean("showTokenMetrics", true)
                        )
                        result.success(settings)
                    }

                    "saveSetting" -> {
                        val key = call.argument<String>("key")!!
                        val value = call.argument<Any>("value")!!
                        
                        prefs.edit().apply {
                            when (value) {
                                is Int -> putInt(key, value)
                                is Long -> putLong(key, value)
                                is Float -> putFloat(key, value)
                                is Double -> putFloat(key, value.toFloat())
                                is Boolean -> putBoolean(key, value)
                                is String -> putString(key, value)
                            }
                            apply()
                        }
                        result.success(true)
                    }

                    "saveAllSettings" -> {
                        prefs.edit().apply {
                            call.argument<Int>("contextSize")?.let { putInt("contextSize", it) }
                            call.argument<Int>("threads")?.let { putInt("threads", it) }
                            call.argument<Double>("temperature")?.let { putFloat("temperature", it.toFloat()) }
                            call.argument<Double>("topP")?.let { putFloat("topP", it.toFloat()) }
                            call.argument<Double>("repeatPenalty")?.let { putFloat("repeatPenalty", it.toFloat()) }
                            call.argument<Int>("maxTokens")?.let { putInt("maxTokens", it) }
                            call.argument<Int>("seed")?.let { putInt("seed", it) }
                            call.argument<String>("systemPrompt")?.let { putString("systemPrompt", it) }
                            call.argument<Boolean>("visionEnabled")?.let { putBoolean("visionEnabled", it) }
                            call.argument<Boolean>("perfOverlayEnabled")?.let { putBoolean("perfOverlayEnabled", it) }
                            call.argument<Boolean>("showTokenMetrics")?.let { putBoolean("showTokenMetrics", it) }
                            apply()
                        }
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun setupPerfChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PERF_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPerformanceStats" -> {
                        result.success(getPerformanceStats())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getPerformanceStats(): Map<String, Any?> {
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memoryInfo = ActivityManager.MemoryInfo()
        activityManager.getMemoryInfo(memoryInfo)

        // Get app PSS memory
        val appPssMb = try {
            val pids = intArrayOf(Process.myPid())
            val memInfos = activityManager.getProcessMemoryInfo(pids)
            if (memInfos.isNotEmpty()) {
                memInfos[0].totalPss / 1024.0  // KB to MB
            } else {
                0.0
            }
        } catch (e: Exception) {
            0.0
        }

        // Get app RSS memory (from /proc)
        val appRssMb = try {
            val statFile = File("/proc/self/statm")
            if (statFile.exists()) {
                val parts = statFile.readText().split(" ")
                if (parts.size > 1) {
                    val rssPages = parts[1].toLongOrNull() ?: 0L
                    (rssPages * 4096) / (1024.0 * 1024.0)  // Pages to MB
                } else 0.0
            } else 0.0
        } catch (e: Exception) {
            0.0
        }

        // Calculate CPU percentage
        val cpuPercent = calculateCpuPercent()

        // Get thermal status (Android Q+)
        val thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val powerManager = context.getSystemService(Context.POWER_SERVICE) as PowerManager
                when (powerManager.currentThermalStatus) {
                    PowerManager.THERMAL_STATUS_NONE -> "Normal"
                    PowerManager.THERMAL_STATUS_LIGHT -> "Light"
                    PowerManager.THERMAL_STATUS_MODERATE -> "Moderate"
                    PowerManager.THERMAL_STATUS_SEVERE -> "Severe"
                    PowerManager.THERMAL_STATUS_CRITICAL -> "Critical"
                    PowerManager.THERMAL_STATUS_EMERGENCY -> "Emergency"
                    PowerManager.THERMAL_STATUS_SHUTDOWN -> "Shutdown"
                    else -> null
                }
            } catch (e: Exception) {
                null
            }
        } else null

        return mapOf(
            "appRssMb" to appRssMb,
            "appPssMb" to appPssMb,
            "availMemMb" to (memoryInfo.availMem / (1024.0 * 1024.0)),
            "totalMemMb" to (memoryInfo.totalMem / (1024.0 * 1024.0)),
            "cpuPercent" to cpuPercent,
            "thermalStatus" to thermalStatus
        )
    }

    private fun calculateCpuPercent(): Double {
        try {
            // Read total CPU time from /proc/stat
            val statFile = RandomAccessFile("/proc/stat", "r")
            val cpuLine = statFile.readLine()
            statFile.close()

            val cpuParts = cpuLine.split("\\s+".toRegex())
            if (cpuParts.size < 8) return 0.0

            val totalCpuTime = (1..7).sumOf { cpuParts[it].toLongOrNull() ?: 0L }

            // Read app CPU time from /proc/self/stat
            val selfStatFile = File("/proc/self/stat")
            val selfStat = selfStatFile.readText()
            val selfParts = selfStat.split(" ")
            
            // utime is at index 13, stime at 14 (0-indexed)
            val appCpuTime = if (selfParts.size > 14) {
                (selfParts[13].toLongOrNull() ?: 0L) + (selfParts[14].toLongOrNull() ?: 0L)
            } else 0L

            val currentTime = System.currentTimeMillis()

            // Calculate delta
            if (lastCpuMeasureTime > 0) {
                val cpuDelta = totalCpuTime - lastCpuTime
                val appDelta = appCpuTime - lastAppCpuTime

                if (cpuDelta > 0) {
                    lastCpuTime = totalCpuTime
                    lastAppCpuTime = appCpuTime
                    lastCpuMeasureTime = currentTime

                    // Calculate percentage (app time / total time * 100 * num_cores)
                    val numCores = Runtime.getRuntime().availableProcessors()
                    return ((appDelta.toDouble() / cpuDelta.toDouble()) * 100.0 * numCores)
                        .coerceIn(0.0, 100.0)
                }
            }

            lastCpuTime = totalCpuTime
            lastAppCpuTime = appCpuTime
            lastCpuMeasureTime = currentTime

            return 0.0
        } catch (e: Exception) {
            return 0.0
        }
    }

    // Called from JNI to send token events
    @Suppress("unused")
    fun onToken(token: String) {
        mainHandler.post {
            eventSink?.success(mapOf(
                "type" to "token",
                "delta" to token
            ))
        }
    }

    // Called from JNI to send first token event
    @Suppress("unused")
    fun onFirstToken(ms: Long) {
        mainHandler.post {
            eventSink?.success(mapOf(
                "type" to "first_token",
                "ms" to ms.toInt()
            ))
        }
    }

    // Called from JNI when generation is complete
    @Suppress("unused")
    fun onComplete(tokens: Int, totalMs: Long, tps: Float) {
        isGenerating.set(false)
        mainHandler.post {
            eventSink?.success(mapOf(
                "type" to "done",
                "tokens" to tokens,
                "totalMs" to totalMs.toInt(),
                "tps" to tps.toDouble()
            ))
        }
    }

    // Called from JNI to send error
    @Suppress("unused")
    fun onError(message: String) {
        sendError(message)
    }

    private fun sendError(message: String) {
        isGenerating.set(false)
        mainHandler.post {
            eventSink?.success(mapOf(
                "type" to "error",
                "message" to message
            ))
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_CODE_PICK_MODEL) {
            val result = pendingPickResult
            val destDir = pendingDestPath
            pendingPickResult = null
            pendingDestPath = null

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result?.success(null) // User cancelled
                return true
            }

            val uri = data.data!!
            
            // Copy file in background
            executor.execute {
                try {
                    val destPath = copyUriToFile(uri, destDir!!)
                    mainHandler.post { result?.success(destPath) }
                } catch (e: Exception) {
                    mainHandler.post { result?.error("COPY_ERROR", e.message, null) }
                }
            }
            return true
        }
        return false
    }

    private fun copyUriToFile(uri: Uri, destDir: String): String {
        // Get filename from URI
        var fileName = "model.gguf"
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0) {
                    fileName = cursor.getString(nameIndex) ?: "model.gguf"
                }
            }
        }

        // Ensure dest directory exists
        val dir = File(destDir)
        if (!dir.exists()) {
            dir.mkdirs()
        }

        val destFile = File(dir, fileName)
        
        // Stream copy with 64KB buffer
        context.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(destFile).use { output ->
                val buffer = ByteArray(65536)
                var bytesRead: Int
                while (input.read(buffer).also { bytesRead = it } != -1) {
                    output.write(buffer, 0, bytesRead)
                }
                output.flush()
            }
        } ?: throw Exception("Cannot open file")

        return destFile.absolutePath
    }

    fun cleanup() {
        executor.execute {
            try {
                nativeFree()
            } catch (e: Exception) {
                // Ignore
            }
        }
        executor.shutdown()
    }
}
