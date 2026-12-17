package app.cue.tv.home

import android.content.Context
import coil.Coil
import coil.ImageLoader
import coil.intercept.Interceptor
import coil.memory.MemoryCache
import coil.request.ImageResult
import coil.size.Dimension

// How the TV app loads pictures (posters, backdrops, logos).
//
// TMDB pictures come in fixed widths, and the server hands out generous
// ones (w500 posters, w1280 backdrops) that a low-power stick then has to
// download and decode, only to shrink them. Each request here asks TMDB for
// the smallest width that still fills the picture's place on screen, and
// never for more than the server named. A poster drawn 168 dp tall gets
// w342 rather than w500, and a small backdrop card gets w300 or w780
// rather than w1280.
//
// Pictures fade in once decoded (S3), except in Light mode, where they
// appear at once and are decoded at half the memory.
object Pictures {
    @Volatile private var installed = false

    fun install(ctx: Context) {
        if (installed) return
        installed = true
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        val light = LightMode.on(ctx) || am.isLowRamDevice
        Coil.setImageLoader(
            ImageLoader.Builder(ctx.applicationContext)
                .components { add(TmdbWidth) }
                .crossfade(if (light) 0 else 200)
                .allowRgb565(light)
                .memoryCache { MemoryCache.Builder(ctx.applicationContext).maxSizePercent(if (light) 0.15 else 0.25).build() }
                .build(),
        )
    }

    private val TMDB = Regex("""^https://image\.tmdb\.org/t/p/(w\d+|original)/""")
    private val WIDTHS = listOf(92, 154, 185, 300, 342, 500, 780, 1280)

    /** The same picture at the smallest TMDB width that's at least [px] wide, and no wider than [url] asked for. */
    fun fit(url: String, px: Int): String {
        val m = TMDB.find(url) ?: return url
        val asked = m.groupValues[1].removePrefix("w").toIntOrNull() ?: Int.MAX_VALUE
        val pick = WIDTHS.firstOrNull { it >= px } ?: return url
        if (pick >= asked) return url
        return url.replaceRange(m.groups[1]!!.range, "w$pick")
    }

    // Restrict larger artwork to full-size backdrops. A 4K ARGB bitmap alone
    // needs about 32 MiB, before the outgoing and preview images are retired.
    fun upgrade(url: String?, width: Int, heapMb: Int, low: Boolean): String? {
        val minimumHeap = if (width > 1920) 384 else 256
        if (low || width <= 1280 || heapMb < minimumHeap) return null
        if (url == null || TMDB.find(url)?.groupValues?.get(1) != "w1280") return null
        return url.replaceFirst("/t/p/w1280/", "/t/p/original/")
    }

    private object TmdbWidth : Interceptor {
        override suspend fun intercept(chain: Interceptor.Chain): ImageResult {
            val req = chain.request
            val url = req.data as? String ?: return chain.proceed(req)
            val px = (chain.size.width as? Dimension.Pixels)?.px ?: return chain.proceed(req)
            val fitted = fit(url, px)
            return chain.proceed(if (fitted == url) req else req.newBuilder().data(fitted).build())
        }
    }
}
