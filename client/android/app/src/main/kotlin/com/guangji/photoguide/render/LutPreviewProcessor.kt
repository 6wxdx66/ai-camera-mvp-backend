package com.guangji.photoguide.render

import android.content.Context
import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import androidx.camera.core.ProcessingException
import androidx.camera.core.SurfaceOutput
import androidx.camera.core.SurfaceProcessor
import androidx.camera.core.SurfaceRequest
import androidx.core.util.Consumer
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Executor
import kotlin.math.floor

/**
 * 实时预览 LUT 处理器（CameraX PREVIEW 专用）。
 *
 * 输入是 CameraX 的 Preview Surface，输出是 PreviewView 的 Surface。
 * OpenGL ES 2.0 + OES external texture + 2D 拼接 LUT。
 * 只作用于预览；拍照原片仍由 ImageCapture 保存，配方随快门快照回传。
 */
class LutPreviewProcessor(
    private val context: Context,
    initialRecipe: FilterRecipe,
    private val onFailure: (Throwable) -> Unit = {},
    private val onFirstFrame: () -> Unit = {},
) : SurfaceProcessor {
    private val frameFailed = java.util.concurrent.atomic.AtomicBoolean(false)
    @Volatile var lastFrameNanos: Long = 0L
        private set
    @Volatile var performance: Map<String,Any?> = emptyMap()
        private set
    private val requestSequence=java.util.concurrent.atomic.AtomicInteger()
    private var initialRecipeReady=initialRecipe.lut == null
    private var firstFrameReported=false
    private data class GlLut(val id: Int,val size: Int)
    private val textures=ContextResources<String,GlLut> { GLES20.glDeleteTextures(1,intArrayOf(it.id),0) }
    private var pendingRecipe: PendingRecipe? = null
    private data class PendingRecipe(val recipe: FilterRecipe, val previous: FilterRecipe,
        val deadline: Long, val callback: (Result<FilterRecipe>) -> Unit)
    @Volatile private var initReady = false
    @Volatile private var closed = false
    private val thread = HandlerThread("GuangjiLutPreview").apply { start() }
    private val handler = Handler(thread.looper)
    val executor: Executor = Executor { command -> handler.post(command) }

    @Volatile private var currentRecipe: FilterRecipe = initialRecipe
    @Volatile private var lutSize: Int = 1
    @Volatile private var intensity: Float = 0f

    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var displayAcquired = false
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglConfig: EGLConfig? = null
    private var eglPbuffer: EGLSurface = EGL14.EGL_NO_SURFACE
    private var outputEglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var outputSurface: Surface? = null
    private var surfaceOutput: SurfaceOutput? = null
    private var inputSurface: Surface? = null
    private var inputSurfaceTexture: SurfaceTexture? = null
    private var inputTextureId = 0
    private var lutTextureId = 0
    private var program = 0
    private var positionHandle = 0
    private var texCoordHandle = 0
    private var texMatrixHandle = 0
    private var srcTextureHandle = 0
    private var lutTextureHandle = 0
    private var intensityHandle = 0
    private var lutSizeHandle = 0
    private var currentLutPath: String? = null
    private var lastLutUploadMs = 0L
    private fun timeoutReason(pending: PendingRecipe): String =
        "FILTER_TIMEOUT: elapsedMs=${(System.nanoTime() - pending.deadline + 1_000_000_000L)/1_000_000}; " +
        "lutUploadMs=$lastLutUploadMs; outputReady=${outputEglSurface != EGL14.EGL_NO_SURFACE}; " +
        "lastFrameAgeMs=${if (lastFrameNanos == 0L) -1 else (System.nanoTime()-lastFrameNanos)/1_000_000}"

    private val vertexBuffer: FloatBuffer = ByteBuffer
        .allocateDirect(QUAD.size * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .apply { put(QUAD); position(0) }
    private val texCoordBuffer: FloatBuffer = ByteBuffer
        .allocateDirect(TEX.size * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .apply { put(TEX); position(0) }

    init {
        handler.post {
            try {
                ensureEgl()
                createProgram()
                createIdentityLut()
                if (initialRecipe.lut == null) applyRecipe(initialRecipe, loadLut = true)
                else PreparedLuts.request(context,initialRecipe.lut).future.whenComplete { _,error ->
                    handler.post {
                        if (closed) return@post
                        if (error != null) onFailure(IllegalStateException("LUT_LOAD_FAILED",error))
                        else try {
                            applyRecipe(initialRecipe,true)
                            initialRecipeReady=true
                            if (inputSurfaceTexture != null) onFrameAvailable()
                        } catch(failure: Exception) { onFailure(failure) }
                    }
                }
                initReady = true
            } catch (error: Exception) {
                initReady = false
                onFailure(IllegalStateException("GL_INIT_FAILED: ${error.message}", error))
            }
        }
    }


    override fun onInputSurface(request: SurfaceRequest) {
        if (closed) { request.willNotProvideSurface(); return }
        try {
            ensureEgl()
            makeCurrent(eglPbuffer)
            releaseInput()
            val texture = createExternalTexture()
            val textureSurface = SurfaceTexture(texture)
            textureSurface.setDefaultBufferSize(
                request.resolution.width,
                request.resolution.height,
            )
            val surface = Surface(textureSurface)
            inputTextureId = texture
            inputSurfaceTexture = textureSurface
            inputSurface = surface
            textureSurface.setOnFrameAvailableListener(
                { if (inputSurfaceTexture === textureSurface) onFrameAvailable() },
                handler,
            )
            request.provideSurface(surface, executor) {
                handler.post { if (inputSurface === surface) releaseInput() }
            }
        } catch (exception: Exception) {
            throw ProcessingException()
        }
    }

    override fun onOutputSurface(surfaceOutput: SurfaceOutput) {
        if (closed) { surfaceOutput.close(); return }
        try {
            ensureEgl()
            makeCurrent(eglPbuffer)
            releaseOutput()
            val surface = surfaceOutput.getSurface(executor) {
                handler.post { if (this.surfaceOutput === surfaceOutput) releaseOutput() }
            }
            this.surfaceOutput = surfaceOutput
            outputSurface = surface
            val config = eglConfig ?: throw IllegalStateException("egl not ready")
            outputEglSurface = EGL14.eglCreateWindowSurface(
                eglDisplay,
                config,
                surface,
                intArrayOf(EGL14.EGL_NONE),
                0,
            )
            makeCurrent(outputEglSurface)
            if (inputSurfaceTexture != null) onFrameAvailable()
        } catch (exception: Exception) {
            throw ProcessingException()
        }
    }

    /** CPU preparation runs separately; a successful callback still requires an actual GL frame. */
    fun updateRecipe(recipe: FilterRecipe, callback: (Result<FilterRecipe>) -> Unit) {
        val sequence=requestSequence.incrementAndGet()
        val requestedAt=System.nanoTime()
        fun submit(hit: Boolean, prepared: PreparedLut?, error: Throwable?, shared: Boolean = hit) {
            val cpuReadyAt=System.nanoTime()
            if (closed) { callback(Result.failure(IllegalStateException("SESSION_INVALIDATED"))); return }
            val posted=handler.post {
                if (closed || sequence != requestSequence.get()) {
                    callback(Result.failure(IllegalStateException("SESSION_INVALIDATED"))); return@post
                }
                performance=mapOf("requestSequence" to sequence,"cpuCacheHit" to hit,"sharedLoadHit" to shared,
                    "firstLoad" to !hit,"resourceReadMs" to (if(hit) 0.0 else prepared?.readMs),
                    "parseMs" to (if(hit) 0.0 else prepared?.parseMs),
                    "cpuPrepareMs" to (if(hit) 0.0 else prepared?.prepareMs),
                    "cpuWaitMs" to (cpuReadyAt-requestedAt)/1e6,
                    "glQueueWaitMs" to (System.nanoTime()-cpuReadyAt)/1e6,"expired" to false)
                if (error != null) { callback(Result.failure(IllegalStateException("LUT_LOAD_FAILED",error))); return@post }
                if (!initReady) { callback(Result.failure(IllegalStateException("GL_INIT_FAILED"))); return@post }
                if (pendingRecipe != null) { callback(Result.failure(IllegalStateException("FILTER_BUSY"))); return@post }
                val pending=PendingRecipe(recipe,currentRecipe,requestedAt+1_000_000_000L,callback)
                pendingRecipe=pending
                val remaining=(pending.deadline-System.nanoTime())/1_000_000
                if (remaining <= 0) { finishRecipe(pending,Result.failure(IllegalStateException(timeoutReason(pending)))); return@post }
                if (outputEglSurface != EGL14.EGL_NO_SURFACE && lastFrameNanos > 0) onFrameAvailable()
                handler.postDelayed({
                    if (pendingRecipe === pending) finishRecipe(pending,Result.failure(IllegalStateException(
                        if(outputEglSurface == EGL14.EGL_NO_SURFACE) "PIPELINE_NOT_READY" else timeoutReason(pending))))
                },remaining)
            }
            if (!posted) callback(Result.failure(IllegalStateException("SESSION_INVALIDATED")))
        }
        if (closed) { callback(Result.failure(IllegalStateException("SESSION_INVALIDATED"))); return }
        val path=recipe.lut ?: FilterCatalog.info(recipe.id).lut
        if (path == null) submit(true,null,null)
        else {
            val wasReady=PreparedLuts.isReady(path)
            val loading=PreparedLuts.request(context,path)
            loading.future.whenComplete { data,error -> submit(wasReady,data,error,loading.hit) }
        }
    }

    private fun finishRecipe(pending: PendingRecipe, result: Result<FilterRecipe>) {
        if (pendingRecipe !== pending) return
        pendingRecipe = null
        performance=performance+mapOf("switchTotalMs" to (System.nanoTime()-pending.deadline+1_000_000_000L)/1e6,
            "expired" to (System.nanoTime() >= pending.deadline),"result" to (result.exceptionOrNull()?.message ?: "APPLIED"))
        if (result.isFailure && !closed) {
            val failedRequestMetrics=performance
            try { applyRecipe(pending.previous, loadLut = true) }
            catch (error: Exception) { onFailure(IllegalStateException("GL_ROLLBACK_FAILED", error)) }
            finally { performance=failedRequestMetrics }
        }
        pending.callback(result)
    }

    fun lastRecipe(): FilterRecipe = currentRecipe

    fun close(onClosed: () -> Unit = {}) {
        if (closed) { onClosed(); return }
        closed = true
        handler.post {
            // Cancellation must settle even if the EGL context has already been lost.
            pendingRecipe?.let { finishRecipe(it, Result.failure(IllegalStateException("SESSION_INVALIDATED"))) }
            try {
                if (eglContext != EGL14.EGL_NO_CONTEXT && eglPbuffer != EGL14.EGL_NO_SURFACE) makeCurrent(eglPbuffer)
            } catch (_: Exception) {
                // Lost EGL context: still release Java and EGL resources.
            } finally {
                try {
                    runCatching { releaseInput() }
                    runCatching { releaseOutput() }
                    runCatching { releaseGl() }
                } finally {
                    onClosed()
                    thread.quitSafely()
                }
            }
        }
    }

    private fun applyRecipe(recipe: FilterRecipe, loadLut: Boolean) {
        val normalized = recipe.normalized()
        val id = FilterCatalog.resolveId(normalized.id)
        val target = FilterCatalog.recipeFor(id, normalized.strength)
        if (target.lut != null && target.lut == currentLutPath) {
            performance=performance+mapOf("glTextureCacheHit" to true,"glSubmitCpuMs" to 0.0)
        }
        if (loadLut && target.lut != null && target.lut != currentLutPath) {
            loadLut(target.lut)
        }
        if (target.lut == null && currentLutPath != null) {
            createIdentityLut()
        }
        currentRecipe = target
        intensity = if (target.id == FilterCatalog.ORIGINAL) 0f else target.strength
    }

    private fun onFrameAvailable() {
        if (closed) return
        val texture = inputSurfaceTexture ?: return
        try {
            // Drain CameraX input even before an output exists; otherwise its buffer queue can stall.
            makeCurrent(if (outputEglSurface == EGL14.EGL_NO_SURFACE) eglPbuffer else outputEglSurface)
            texture.updateTexImage()
            if (texture.timestamp <= 0L) return
            val output = surfaceOutput ?: return
            if (outputEglSurface == EGL14.EGL_NO_SURFACE) return
            makeCurrent(outputEglSurface)
            val pending = pendingRecipe
            if (pending != null) {
                if (System.nanoTime() >= pending.deadline) {
                    finishRecipe(pending, Result.failure(IllegalStateException(timeoutReason(pending))))
                } else try { applyRecipe(pending.recipe, loadLut = true) }
                catch (error: Exception) {
                    currentLutPath = null
                    finishRecipe(pending, Result.failure(IllegalStateException("LUT_LOAD_FAILED: ${error.message}", error)))
                }
            }
            pendingRecipe?.let { pending ->
                if (System.nanoTime() >= pending.deadline) finishRecipe(pending,
                    Result.failure(IllegalStateException(timeoutReason(pending))))
            }
            val inputMatrix = FloatArray(16)
            val updatedMatrix = FloatArray(16)
            texture.getTransformMatrix(inputMatrix)
            output.updateTransformMatrix(updatedMatrix, inputMatrix)

            val size = output.size
            GLES20.glViewport(0, 0, size.width, size.height)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glUseProgram(program)
            GLES20.glUniformMatrix4fv(texMatrixHandle, 1, false, updatedMatrix, 0)

            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, inputTextureId)
            GLES20.glUniform1i(srcTextureHandle, 0)

            GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, lutTextureId)
            GLES20.glUniform1i(lutTextureHandle, 1)
            GLES20.glUniform1f(intensityHandle, intensity)
            GLES20.glUniform1f(lutSizeHandle, lutSize.toFloat())

            positionHandle = GLES20.glGetAttribLocation(program, "aPosition")
            texCoordHandle = GLES20.glGetAttribLocation(program, "aTexCoord")
            vertexBuffer.position(0)
            GLES20.glEnableVertexAttribArray(positionHandle)
            GLES20.glVertexAttribPointer(positionHandle, 2, GLES20.GL_FLOAT, false, 0, vertexBuffer)
            texCoordBuffer.position(0)
            GLES20.glEnableVertexAttribArray(texCoordHandle)
            GLES20.glVertexAttribPointer(texCoordHandle, 2, GLES20.GL_FLOAT, false, 0, texCoordBuffer)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GLES20.glDisableVertexAttribArray(positionHandle)
            GLES20.glDisableVertexAttribArray(texCoordHandle)
            check(GLES20.glGetError() == GLES20.GL_NO_ERROR) { "GL_DRAW_FAILED" }
            check(EGL14.eglSwapBuffers(eglDisplay, outputEglSurface)) { "GL_SWAP_FAILED" }
            lastFrameNanos = System.nanoTime()
            if (!firstFrameReported && initialRecipeReady) {
                firstFrameReported=true
                onFirstFrame()
                PreparedLuts.preload(context)
            }
            if (pendingRecipe != null) performance=performance+mapOf("firstEffectiveFrameMs" to
                (lastFrameNanos-pendingRecipe!!.deadline+1_000_000_000L)/1e6)
            pendingRecipe?.let { pending ->
                if (lastFrameNanos >= pending.deadline) finishRecipe(pending,
                    Result.failure(IllegalStateException(timeoutReason(pending))))
                else finishRecipe(pending, Result.success(currentRecipe))
            }
        } catch (failure: Exception) {
            pendingRecipe?.let { finishRecipe(it, Result.failure(IllegalStateException("GL_RUNTIME_FAILED", failure))) }
            if (frameFailed.compareAndSet(false, true)) onFailure(failure)
        }
    }

    private fun createExternalTexture(): Int {
        val ids = IntArray(1)
        GLES20.glGenTextures(1, ids, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, ids[0])
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MIN_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MAG_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_S,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_T,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        return ids[0]
    }

    private fun loadLut(path: String) {
        val prepared=PreparedLuts.ready(path) // Completed CPU data only; never waits or parses on GL.
        val hit=textures.contains(path)
        val begin=System.nanoTime()
        val texture=textures.get(path) {
            val ids=IntArray(1);GLES20.glGenTextures(1,ids,0)
            try {
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,ids[0])
                configureLutTexture()
                val pixels=prepared.rgba.duplicate().apply { position(0) }
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D,0,GLES20.GL_RGBA,prepared.size*prepared.size,
                    prepared.size,0,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,pixels)
                check(GLES20.glGetError() == GLES20.GL_NO_ERROR) { "LUT_UPLOAD_FAILED" }
                GlLut(ids[0],prepared.size)
            } catch(error: Exception) { GLES20.glDeleteTextures(1,ids,0);throw error }
        }
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture.id)
        val elapsed=(System.nanoTime()-begin)/1e6
        performance=performance+mapOf("glTextureCacheHit" to hit,"glSubmitCpuMs" to (if(hit) 0.0 else elapsed),
            "gpuExecutionMs" to "not_measured")
        lutTextureId=texture.id;lutSize=texture.size;currentLutPath=path
        lastLutUploadMs=elapsed.toLong()
    }

    private fun configureLutTexture() {
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
    }
    private fun createIdentityLut() {
        val texture=textures.get("original") {
            val ids=IntArray(1);GLES20.glGenTextures(1,ids,0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,ids[0]);configureLutTexture()
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D,0,GLES20.GL_RGBA,1,1,0,GLES20.GL_RGBA,
                GLES20.GL_UNSIGNED_BYTE,ByteBuffer.allocateDirect(4).apply { putInt(-1);flip() })
            GlLut(ids[0],1)
        }
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture.id)
        lutTextureId=texture.id;lutSize=1;currentLutPath=null
    }
    private fun releaseLut() {
        textures.clear();lutTextureId=0;currentLutPath=null;lutSize=1
    }

    private fun ensureEgl() {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) return
        synchronized(displayLock) {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (displayUsers == 0) {
                val version = IntArray(2)
                check(EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) { "GL_INIT_FAILED" }
            }
            displayUsers++
            displayAcquired = true
        }
        val configAttribs = intArrayOf(
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val numConfigs = IntArray(1)
        if (!EGL14.eglChooseConfig(eglDisplay, configAttribs, 0, configs, 0, 1, numConfigs, 0) ||
            numConfigs[0] <= 0
        ) {
            throw IllegalStateException("eglChooseConfig failed")
        }
        val config = configs[0] ?: throw IllegalStateException("no egl config")
        eglConfig = config
        val contextAttribs = intArrayOf(
            EGL14.EGL_CONTEXT_CLIENT_VERSION, 2,
            EGL14.EGL_NONE,
        )
        eglContext = EGL14.eglCreateContext(
            eglDisplay,
            config,
            EGL14.EGL_NO_CONTEXT,
            contextAttribs,
            0,
        )
        eglPbuffer = EGL14.eglCreatePbufferSurface(
            eglDisplay,
            config,
            intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE),
            0,
        )
        makeCurrent(eglPbuffer)
    }

    private fun makeCurrent(surface: EGLSurface) {
        if (!EGL14.eglMakeCurrent(eglDisplay, surface, surface, eglContext)) {
            throw IllegalStateException("eglMakeCurrent failed")
        }
    }

    private fun createProgram() {
        val vertex = compile(
            GLES20.GL_VERTEX_SHADER,
            """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            uniform mat4 uTexMatrix;
            varying vec2 vTexCoord;
            void main() {
                gl_Position = aPosition;
                vTexCoord = (uTexMatrix * vec4(aTexCoord, 0.0, 1.0)).xy;
            }
            """.trimIndent(),
        )
        val fragment = compile(
            GLES20.GL_FRAGMENT_SHADER,
            """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vTexCoord;
            uniform samplerExternalOES sTexture;
            uniform sampler2D sLut;
            uniform float uIntensity;
            uniform float uLutSize;
            vec3 sampleLut(vec3 c) {
                float n = max(uLutSize, 1.0);
                float b = c.b * (n - 1.0);
                float b0 = floor(b);
                float b1 = min(b0 + 1.0, n - 1.0);
                float f = b - b0;
                float x0 = (b0 * n + c.r * (n - 1.0) + 0.5) / (n * n);
                float x1 = (b1 * n + c.r * (n - 1.0) + 0.5) / (n * n);
                float y = (c.g * (n - 1.0) + 0.5) / n;
                vec3 c0 = texture2D(sLut, vec2(x0, y)).rgb;
                vec3 c1 = texture2D(sLut, vec2(x1, y)).rgb;
                return mix(c0, c1, f);
            }
            void main() {
                vec3 src = texture2D(sTexture, vTexCoord).rgb;
                vec3 graded = sampleLut(src);
                gl_FragColor = vec4(mix(src, graded, uIntensity), 1.0);
            }
            """.trimIndent(),
        )
        program = GLES20.glCreateProgram()
        GLES20.glAttachShader(program, vertex)
        GLES20.glAttachShader(program, fragment)
        GLES20.glLinkProgram(program)
        val status = IntArray(1)
        GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, status, 0)
        if (status[0] != GLES20.GL_TRUE) {
            throw IllegalStateException("LUT shader link failed")
        }
        GLES20.glDeleteShader(vertex)
        GLES20.glDeleteShader(fragment)
        texMatrixHandle = GLES20.glGetUniformLocation(program, "uTexMatrix")
        srcTextureHandle = GLES20.glGetUniformLocation(program, "sTexture")
        lutTextureHandle = GLES20.glGetUniformLocation(program, "sLut")
        intensityHandle = GLES20.glGetUniformLocation(program, "uIntensity")
        lutSizeHandle = GLES20.glGetUniformLocation(program, "uLutSize")
    }

    private fun compile(type: Int, source: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, source)
        GLES20.glCompileShader(shader)
        val status = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, status, 0)
        if (status[0] != GLES20.GL_TRUE) {
            throw IllegalStateException(GLES20.glGetShaderInfoLog(shader))
        }
        return shader
    }

    private fun releaseInput() {
        inputSurfaceTexture?.setOnFrameAvailableListener(null)
        inputSurfaceTexture?.release()
        inputSurfaceTexture = null
        inputSurface?.release()
        inputSurface = null
        if (inputTextureId != 0) {
            GLES20.glDeleteTextures(1, intArrayOf(inputTextureId), 0)
            inputTextureId = 0
        }
    }

    private fun releaseOutput() {
        val previous = surfaceOutput
        surfaceOutput = null
        outputSurface = null
        if (outputEglSurface != EGL14.EGL_NO_SURFACE) {
            runCatching { makeCurrent(eglPbuffer) }
            EGL14.eglDestroySurface(eglDisplay, outputEglSurface)
            outputEglSurface = EGL14.EGL_NO_SURFACE
        }
        previous?.close()
    }

    private fun releaseGl() {
        releaseLut()
        if (program != 0) {
            GLES20.glDeleteProgram(program)
            program = 0
        }
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        }
        if (eglPbuffer != EGL14.EGL_NO_SURFACE) {
            EGL14.eglDestroySurface(eglDisplay, eglPbuffer)
            eglPbuffer = EGL14.EGL_NO_SURFACE
        }
        if (eglContext != EGL14.EGL_NO_CONTEXT) {
            EGL14.eglDestroyContext(eglDisplay, eglContext)
            eglContext = EGL14.EGL_NO_CONTEXT
        }
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            EGL14.eglReleaseThread()
            synchronized(displayLock) {
                if (displayAcquired) {
                    displayUsers--
                    if (displayUsers == 0) EGL14.eglTerminate(eglDisplay)
                    displayAcquired = false
                }
                eglDisplay = EGL14.EGL_NO_DISPLAY
            }
        }
    }

    companion object {
        private val displayLock = Any()
        private var displayUsers = 0
        private val QUAD = floatArrayOf(
            -1f, -1f,
            1f, -1f,
            -1f, 1f,
            1f, 1f,
        )
        private val TEX = floatArrayOf(
            0f, 0f,
            1f, 0f,
            0f, 1f,
            1f, 1f,
        )
    }
}
