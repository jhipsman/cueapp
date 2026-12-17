package me.cuetv.player

import androidx.compose.foundation.layout.Box
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import androidx.compose.ui.geometry.Offset
import kotlin.math.*

@Composable
internal fun Sunset() {
    Box(Modifier.fillMaxSize().drawWithCache {
        val w = size.width
        val h = size.height
        val center = Offset(w*.75f, h*.41f)
        val sky = Brush.verticalGradient(listOf(Color(0xff102352),Color(0xff746fae),
            Color(0xffffada0),Color(0xff55497a),Color(0xff0c142b)))
        val glow = Brush.radialGradient(listOf(Color(0xffffdea2), Color.Transparent), center, h*.38f)
        val colors = listOf(0xffa7738d,0xff765680,0xff493c6c,0xff2f2d55,0xff161e3b)
        val ridges = colors.mapIndexed { j, color ->
            val ridge = Path()
            ridge.moveTo(0f,h)
            for (i in 0..600) {
                val x = i/600f
                ridge.lineTo(x*w,h*(.55f+j*.037f-abs(x-.73f)*.86f+sin(17*x+j)*.036f+
                    sin(48*x+j)*.009f+sin(217*x+j)*.003f))
            }
            ridge.lineTo(w,h)
            ridge.close()
            ridge to Color(color)
        }
        val shade = Brush.verticalGradient(listOf(Color.Transparent, Color(0xa0080e22)), startY = h*.66f)
        val vignette = Brush.horizontalGradient(listOf(Color(0xf4070b19),Color(0x99070b19),Color(0x00070b19)))
        onDrawBehind {
            drawRect(sky)
            drawCircle(glow, h*.38f, center)
            drawCircle(Color(0xfffff6d8), h*.063f, center)
            ridges.forEach { (path, color) -> drawPath(path, color) }
            drawRect(shade)
            drawRect(vignette)
        }
    })
}
