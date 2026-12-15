package app.cue.tv

import android.content.Context
import android.graphics.Typeface
import android.os.Build
import android.widget.TextView

// The TV app's fonts: Inter for every word and number (a clean, even face
// that reads well from the sofa), with numbers drawn at one width so times
// and channel numbers line up; Sora only for Cue's own name, as on its web
// pages (assets/fonts).
object Fonts {
    private val cache = HashMap<String, Typeface>()

    const val INTER = "fonts/InterVariable.ttf"

    // Headings and names: Inter, heavier.
    fun display(ctx: Context, weight: Int = 700): Typeface = load(ctx, INTER, weight)

    fun text(ctx: Context, weight: Int = 400): Typeface = load(ctx, INTER, weight)

    // Times and numbers: Inter at medium weight; pair with [numbers] so the
    // digits keep one width.
    fun mono(ctx: Context): Typeface = load(ctx, INTER, 500)

    // Cue's name in its logo lettering.
    fun brand(ctx: Context, weight: Int = 700): Typeface = load(ctx, "fonts/Sora-Variable.ttf", weight)

    // Digits of one width in a TextView (times that tick, channel numbers).
    fun numbers(v: TextView) {
        v.fontFeatureSettings = "tnum"
    }

    private fun load(ctx: Context, path: String, weight: Int): Typeface = cache.getOrPut("$path@$weight") {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Typeface.Builder(ctx.assets, path).setFontVariationSettings("'wght' $weight").build()
            } else {
                Typeface.create(Typeface.createFromAsset(ctx.assets, path), if (weight >= 600) Typeface.BOLD else Typeface.NORMAL)
            }
        } catch (e: Exception) {
            if (weight >= 600) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        }
    }
}
