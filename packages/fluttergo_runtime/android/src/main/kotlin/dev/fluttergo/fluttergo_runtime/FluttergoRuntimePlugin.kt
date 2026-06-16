package dev.fluttergo.fluttergo_runtime

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ApplicationInfo
import android.content.res.AssetManager
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.util.concurrent.CopyOnWriteArraySet

class FluttergoRuntimePlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var host: RuntimeHost

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "fluttergo_runtime")
        channel.setMethodCallHandler(this)
        host = RuntimeHost(binding.applicationContext, channel)
        binding.platformViewRegistry.registerViewFactory(
            "fluttergo/runtime-view",
            RuntimeViewFactory(host),
        )
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "isSupported" -> result.success(host.isDebuggable)
            "getRuntimeInfo" -> result.success(host.runtimeInfo)
            "loadBundle" -> {
                val archivePath = call.argument<String>("archivePath")
                val bundleDirectoryPath =
                    call.argument<String>("bundleDirectoryPath")
                val assetBundlePath =
                    call.argument<String>("assetBundlePath") ?: "flutter_assets"
                val enablePlugins = call.argument<Boolean>("enablePlugins") ?: false
                if (archivePath == null || bundleDirectoryPath == null) {
                    result.error(
                        "invalid-arguments",
                        "archivePath and bundleDirectoryPath are required",
                        null,
                    )
                    return
                }
                try {
                    val loadedViews = host.loadBundle(
                        archivePath,
                        bundleDirectoryPath,
                        assetBundlePath,
                        enablePlugins,
                    )
                    result.success(
                        mapOf(
                            "loadedViews" to loadedViews,
                            "archivePath" to archivePath,
                        ),
                    )
                } catch (error: Throwable) {
                    result.error(
                        "runtime-load-failed",
                        error.message,
                        error.stackTraceToString(),
                    )
                }
            }
            "stop" -> {
                host.stop()
                result.success(null)
            }
            "refreshViews" -> {
                host.refreshViews()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        host.dispose()
    }
}

private class RuntimeHost(
    private val context: Context,
    private val channel: MethodChannel,
) {
    private val views = CopyOnWriteArraySet<RuntimePlatformView>()
    private var currentRuntime: RuntimeRequest? = null
    var runtimeInfo: Map<String, String>? = null
        private set

    val isDebuggable: Boolean
        get() =
            context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    fun register(view: RuntimePlatformView) {
        views.add(view)
        currentRuntime?.let(view::loadBundle)
    }

    fun unregister(view: RuntimePlatformView) {
        views.remove(view)
    }

    fun loadBundle(
        archivePath: String,
        bundleDirectoryPath: String,
        assetBundlePath: String,
        enablePlugins: Boolean,
    ): Int {
        check(isDebuggable) {
            "Dynamic Dart execution is only enabled in a debuggable FlutterGo host."
        }
        val archive = File(archivePath).canonicalFile
        check(archive.isFile) { "Runtime archive does not exist: $archive" }
        val bundleDirectory = File(bundleDirectoryPath).canonicalFile
        check(bundleDirectory.isDirectory) {
            "Runtime bundle directory does not exist: $bundleDirectory"
        }
        check(File(bundleDirectory, "kernel_blob.bin").isFile) {
            "Runtime bundle is missing kernel_blob.bin: $bundleDirectory"
        }
        val request = RuntimeRequest(
            archivePath = archive.path,
            bundleDirectoryPath = bundleDirectory.path,
            assetBundlePath = assetBundlePath,
            enablePlugins = enablePlugins,
        )
        currentRuntime = request
        runtimeInfo = null
        views.forEach { it.loadBundle(request) }
        return views.size
    }

    fun reportRuntimeInfo(isolateId: String, attempt: Int = 0) {
        val vmServiceUri = FlutterJNI.getVMServiceUri()
        if (vmServiceUri == null) {
            if (attempt < 100) {
                Handler(Looper.getMainLooper()).postDelayed(
                    { reportRuntimeInfo(isolateId, attempt + 1) },
                    100,
                )
            }
            return
        }
        runtimeInfo = mapOf(
            "isolateId" to isolateId,
            "vmServiceUri" to vmServiceUri,
        )
        channel.invokeMethod("runtimeInfo", runtimeInfo)
    }

    fun stop() {
        currentRuntime = null
        runtimeInfo = null
        views.forEach(RuntimePlatformView::stop)
    }

    fun refreshViews() {
        views.forEach(RuntimePlatformView::refresh)
    }

    fun dispose() {
        stop()
        views.clear()
    }
}

private data class RuntimeRequest(
    val archivePath: String,
    val bundleDirectoryPath: String,
    val assetBundlePath: String,
    val enablePlugins: Boolean,
)

private class RuntimeViewFactory(
    private val host: RuntimeHost,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(
        context: Context,
        viewId: Int,
        args: Any?,
    ): PlatformView = RuntimePlatformView(context, host)
}

private class RuntimePlatformView(
    context: Context,
    private val host: RuntimeHost,
) : PlatformView {
    private val container = FrameLayout(context)
    private var engine: FlutterEngine? = null
    private var flutterView: FlutterView? = null
    private var runtimeAssets: AssetManager? = null

    init {
        host.register(this)
    }

    override fun getView(): View = container

    fun loadBundle(request: RuntimeRequest) {
        stop()
        val assets = createRuntimeAssetManager(request.archivePath)
        assets.open("${request.assetBundlePath}/shaders/stretch_effect.frag").use { }
        val runtimeContext = RuntimeAssetContext(container.context, assets)
        val runtimeFlutterJni = FlutterJNI()
        val nextEngine = FlutterEngine(
            runtimeContext,
            null,
            runtimeFlutterJni,
            null,
            request.enablePlugins,
        )
        val nextView = FlutterView(
            container.context,
            FlutterTextureView(container.context),
        )
        nextView.attachToFlutterEngine(nextEngine)
        container.addView(
            nextView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
        nextEngine.dartExecutor.setIsolateServiceIdListener {
            host.reportRuntimeInfo(it)
        }
        nextEngine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(request.bundleDirectoryPath, "main"),
        )
        runtimeFlutterJni.updateJavaAssetManager(
            assets,
            request.assetBundlePath,
        )
        engine = nextEngine
        flutterView = nextView
        runtimeAssets = assets
    }

    fun stop() {
        flutterView?.detachFromFlutterEngine()
        container.removeAllViews()
        engine?.destroy()
        runtimeAssets?.close()
        flutterView = null
        engine = null
        runtimeAssets = null
    }

    fun refresh() {
        val activeEngine = engine ?: return
        val activeView = flutterView ?: return
        activeView.detachFromFlutterEngine()
        activeView.attachToFlutterEngine(activeEngine)
        activeEngine.lifecycleChannel.appIsResumed()
        activeView.requestLayout()
        activeView.invalidate()
    }

    override fun dispose() {
        host.unregister(this)
        stop()
    }
}

private class RuntimeAssetContext(
    base: Context,
    private val runtimeAssets: AssetManager,
) : ContextWrapper(base) {
    override fun getAssets(): AssetManager = runtimeAssets

    override fun createPackageContext(
        packageName: String,
        flags: Int,
    ): Context = this
}

@Suppress("DiscouragedPrivateApi")
private fun createRuntimeAssetManager(archivePath: String): AssetManager {
    val constructor = AssetManager::class.java.getDeclaredConstructor()
    constructor.isAccessible = true
    val assetManager = constructor.newInstance()
    val addAssetPath = AssetManager::class.java.getDeclaredMethod(
        "addAssetPath",
        String::class.java,
    )
    addAssetPath.isAccessible = true
    val cookie = addAssetPath.invoke(assetManager, archivePath) as Int
    check(cookie != 0) { "Android rejected runtime asset archive: $archivePath" }
    return assetManager
}
