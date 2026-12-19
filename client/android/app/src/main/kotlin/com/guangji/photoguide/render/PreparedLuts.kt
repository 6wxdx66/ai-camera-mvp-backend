package com.guangji.photoguide.render

import android.content.Context
import java.nio.ByteBuffer
import java.util.concurrent.Executors

data class PreparedLut(val size: Int, val rgba: ByteBuffer, val readMs: Double,
    val parseMs: Double, val prepareMs: Double) {
    companion object {
        fun from(lut: Lut3D): PreparedLut {
            val start=System.nanoTime()
            val n=lut.size
            val bytes=ByteBuffer.allocateDirect(n*n*n*4)
            // Same b/g/r indexing, row layout, rounding and clamping as the old Bitmap.
            for(g in 0 until n) for(b in 0 until n) for(r in 0 until n) {
                val i=(b*n+g)*n+r
                bytes.put((lut.red[i].coerceIn(0f,1f)*255f+0.5f).toInt().toByte())
                bytes.put((lut.green[i].coerceIn(0f,1f)*255f+0.5f).toInt().toByte())
                bytes.put((lut.blue[i].coerceIn(0f,1f)*255f+0.5f).toInt().toByte())
                bytes.put(255.toByte())
            }
            bytes.flip()
            return PreparedLut(n,bytes.asReadOnlyBuffer(),lut.readMs,lut.parseMs,(System.nanoTime()-start)/1e6)
        }
    }
}

object PreparedLuts {
    private val executor=Executors.newSingleThreadExecutor { task -> Thread(task,"LutCpuPrepare").apply { isDaemon=true } }
    @Volatile private var applicationContext: Context? = null
    private val cache=SharedLoadCache<String,PreparedLut>(executor) { path ->
        PreparedLut.from(Lut3D.load(checkNotNull(applicationContext),path))
    }
    fun request(context: Context,path: String): SharedLoadCache.Load<PreparedLut> {
        applicationContext=context.applicationContext
        require(FilterCatalog.filters.any { it.lut==path }) { "UNKNOWN_LUT" }
        return cache.request(path)
    }
    fun ready(path: String): PreparedLut = checkNotNull(cache.ready(path)) { "LUT_CPU_NOT_READY" }
    fun isReady(path: String): Boolean = cache.ready(path) != null
    fun preload(context: Context) { FilterCatalog.filters.mapNotNull { it.lut }.forEach { request(context,it) } }
}
