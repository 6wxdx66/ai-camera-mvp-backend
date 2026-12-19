package com.guangji.photoguide.render

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class LutPerformanceTest {
    private fun asset(id: String)=File("../../assets/luts/$id.cube").readText()
    private fun oldParse(text: String): Lut3D {
        var n=0;val values=ArrayList<Float>()
        for(raw in text.lines()) {
            val line=raw.trim()
            if(line.isEmpty() || line.startsWith("#")) continue
            if(line.startsWith("LUT_3D_SIZE")) n=line.split(Regex("\\s+")).last().toInt()
            else if(!listOf("TITLE","DOMAIN_MIN","DOMAIN_MAX","LUT_1D_SIZE").any { line.startsWith(it) }) {
                val p=line.split(Regex("\\s+"));values.add(p[0].toFloat());values.add(p[1].toFloat());values.add(p[2].toFloat())
            }
        }
        return Lut3D(n,FloatArray(n*n*n){values[it*3]},FloatArray(n*n*n){values[it*3+1]},FloatArray(n*n*n){values[it*3+2]})
    }
    @Test fun formalLutsMatchOldParserAndPackedPixelLayoutExactly() {
        for(id in listOf("film","ccd","instant")) {
            val text=asset(id);val old=oldParse(text);val new=Lut3D.parse(text)
            assertArrayEquals(old.red,new.red,0f);assertArrayEquals(old.green,new.green,0f);assertArrayEquals(old.blue,new.blue,0f)
            val ready=PreparedLut.from(new);val bytes=ready.rgba.duplicate();val n=new.size
            for(g in 0 until n) for(b in 0 until n) for(r in 0 until n) {
                val i=(b*n+g)*n+r
                for(v in listOf(old.red[i],old.green[i],old.blue[i]))
                    assertEquals((v.coerceIn(0f,1f)*255+.5f).toInt(),bytes.get().toInt() and 255)
                assertEquals(255,bytes.get().toInt() and 255)
            }
        }
    }
    @Test fun concurrentSameLutHasOneParseAndOnePreparation() {
        val executor=Executors.newFixedThreadPool(4);val count=AtomicInteger()
        try {
            val source=asset("film")
            val cache=SharedLoadCache<String,PreparedLut>(executor) { count.incrementAndGet();PreparedLut.from(Lut3D.parse(source)) }
            val results=(1..32).map { cache.request("film") }
            val first=results.first().future.get(5,TimeUnit.SECONDS)
            results.forEach { assertSame(first,it.future.get(5,TimeUnit.SECONDS)) }
            assertEquals(1,count.get());assertEquals(31,results.count{it.hit})
            assertSame(first,cache.ready("film"))
        } finally {executor.shutdownNow()}
    }
    @Test fun failedLoadCanRetryWithoutPoisoningCache() {
        val count=AtomicInteger();val direct=java.util.concurrent.Executor{it.run()}
        val cache=SharedLoadCache<String,Int>(direct) { if(count.incrementAndGet()==1) error("load failed") else 9 }
        assertTrue(cache.request("film").future.isCompletedExceptionally)
        assertEquals(9,cache.request("film").future.get().toInt());assertEquals(2,count.get())
    }
    @Test fun textureHandlesAreReusedOnlyWithinOwningContext() {
        var created=0;val released=mutableListOf<Int>()
        val context=ContextResources<String,Int>{released.add(it)}
        val old=context.get("film"){++created}
        assertEquals(old,context.get("film"){++created});assertEquals(1,created)
        context.clear();assertEquals(listOf(old),released)
        val next=context.get("film"){++created}
        assertNotEquals(old,next);context.clear();context.clear();assertEquals(2,released.size)
    }
    @Test fun badLutIsRejected() { try {Lut3D.parse("LUT_3D_SIZE 17\n0 0 0");fail("truncated LUT accepted")}catch(_:IllegalArgumentException){} }
    @Test fun desktopParserComparison() {
        val source=asset("film")
        val old=mutableListOf<Double>();val new=mutableListOf<Double>()
        repeat(5) {
            var start=System.nanoTime();oldParse(source);old.add((System.nanoTime()-start)/1e6)
            start=System.nanoTime();Lut3D.parse(source);new.add((System.nanoTime()-start)/1e6)
        }
        println("DESKTOP_ONLY oldParseMedianMs=${old.sorted()[2]} newParseMedianMs=${new.sorted()[2]}; no device/GPU inference")
    }
}
